-- v03: identical result set to v02, restructured to kill the per-row work.
--
-- v02 evaluated five correlated subqueries once per output row. Three of them
-- read `publication_ontologies`, which is itself a view joining
-- publications x publications x containers on
--     root.id = ANY (string_to_array(sub.ancestry, '/')::int[])
-- an unindexable predicate, so every evaluation is a full join. A fourth read
-- `publication_authors`, a view doing jsonb_array_elements + DISTINCT over all
-- of publications. The fifth re-scanned `collections` for the
-- 'Published Elements' roots once per candidate collection per row.
--
-- At 9,273 rows that is ~28k executions of the ontologies join. Measured in
-- production on 2026-07-27: 2,663,807 ms (44m24s) to refresh, i.e. 287 ms/row.
--
-- v03 computes each aggregate exactly once in a MATERIALIZED CTE and LEFT JOINs
-- the result. The SELECT list — names, order and types — is byte-identical to
-- v02 on purpose: `v_publication_search` does `SELECT *` over this MV UNION ALL
-- the delta view, so the two must stay in lockstep. Keep
-- `v_publication_search_delta_v03.sql` in sync with any change here.
WITH onto_terms AS MATERIALIZED (
  -- Single pass over publication_ontologies. Grouping by term_id first
  -- reproduces v02's inner `MIN(label) GROUP BY term_id` for
  -- ontology_term_labels. The NULL-term_id group is deliberately kept so that
  -- SUM(n) below still matches v02's ana_count, which counted *all* rows for
  -- the element, not just the ones with a term_id.
  SELECT
    po.element_type,
    po.element_id,
    po.term_id,
    MIN(po.label) AS label,
    COUNT(*)      AS n
  FROM public.publication_ontologies po
  GROUP BY po.element_type, po.element_id, po.term_id
),
onto AS MATERIALIZED (
  SELECT
    ot.element_type,
    ot.element_id,
    -- DISTINCT is redundant after the GROUP BY above but is retained because it
    -- sorts the array, matching v02's `array_agg(DISTINCT po.term_id)` exactly.
    array_agg(DISTINCT ot.term_id) FILTER (WHERE ot.term_id IS NOT NULL)          AS term_ids,
    jsonb_object_agg(ot.term_id, ot.label) FILTER (WHERE ot.term_id IS NOT NULL)  AS term_labels,
    SUM(ot.n)::int                                                                AS ana_count
  FROM onto_terms ot
  GROUP BY ot.element_type, ot.element_id
),
authors AS MATERIALIZED (
  SELECT
    pa.element_type,
    pa.element_id,
    array_agg(DISTINCT (pa.author_id)::int) AS author_ids
  FROM public.publication_authors pa
  WHERE pa.state     = 'completed'
    AND pa.author_id ~ '^\d+$'
  GROUP BY pa.element_type, pa.element_id
),
pub_elem_roots AS MATERIALIZED (
  -- v02 re-derived this set inside an EXISTS for every candidate collection of
  -- every row. It is a handful of ids; resolve it once and let the LATERALs
  -- below match against the small in-memory list.
  SELECT pe.id
  FROM public.collections pe
  WHERE pe.label      = 'Published Elements'
    AND pe.deleted_at IS NULL
)
SELECT
  p.id                                                         AS publication_id,
  p.element_type                                               AS element_type,
  p.element_id                                                 AS element_id,
  p.published_by                                               AS published_by,
  p.published_at                                               AS published_at,
  EXTRACT(YEAR FROM p.published_at)::int                       AS year_published,
  p.doi_id                                                     AS doi_id,
  COALESCE((p.taggable_data ->> 'scheme_only')::boolean, FALSE) AS scheme_only,
  CASE WHEN p.element_type = 'Reaction' THEN r.rxno ELSE NULL END AS reaction_rxno,
  m.id                                                         AS molecule_id,
  m.iupac_name                                                 AS mol_iupac_name,
  m.inchikey                                                   AS mol_inchikey,
  m.inchistring                                                AS mol_inchistring,
  m.cano_smiles                                                AS mol_cano_smiles,
  m.sum_formular                                               AS mol_sum_formular,
  COALESCE(a.author_ids, ARRAY[]::int[])                       AS author_ids,
  COALESCE(o.term_ids, ARRAY[]::text[])                        AS ontology_term_ids,
  COALESCE(o.term_labels, '{}'::jsonb)                         AS ontology_term_labels,
  -- Left as a subquery: it only reads p.taggable_data on the current row, so it
  -- touches no other relation and costs nothing to keep inline.
  COALESCE((
    SELECT array_agg(DISTINCT TRIM(aff.value))
    FROM jsonb_each_text(COALESCE(p.taggable_data -> 'affiliations', '{}'::jsonb)) AS aff(key, value)
    WHERE COALESCE(TRIM(aff.value), '') <> ''
  ), ARRAY[]::text[])                                          AS institution_names,
  COALESCE(
    CASE
      WHEN p.element_type = 'Sample'   THEN se.label
      WHEN p.element_type = 'Reaction' THEN re.label
    END,
    ''
  )                                                            AS embargo_label,
  COALESCE(o.ana_count, 0)                                     AS ana_count
FROM public.publications p
LEFT JOIN public.samples   s ON p.element_type = 'Sample'   AND s.id = p.element_id   AND s.deleted_at IS NULL
LEFT JOIN public.molecules m ON p.element_type = 'Sample'   AND m.id = s.molecule_id  AND m.deleted_at IS NULL
LEFT JOIN public.reactions r ON p.element_type = 'Reaction' AND r.id = p.element_id   AND r.deleted_at IS NULL
LEFT JOIN authors a ON a.element_type = p.element_type AND a.element_id = p.element_id
LEFT JOIN onto    o ON o.element_type = p.element_type AND o.element_id = p.element_id
-- Embargo label stays row-driven via LATERAL so it keeps using
-- index_collections_samples_on_sample_id_and_collection_id; only the
-- 'Published Elements' lookup was hoisted out. NB: v02 filtered
-- j.deleted_at IS NULL for reactions but not for samples — that asymmetry is
-- preserved verbatim.
LEFT JOIN LATERAL (
  SELECT c.label
  FROM public.collections_samples j
  INNER JOIN public.collections c ON c.id = j.collection_id AND c.deleted_at IS NULL
  WHERE p.element_type = 'Sample'
    AND j.sample_id    = p.element_id
    AND EXISTS (
      SELECT 1 FROM pub_elem_roots pr
      WHERE c.ancestry LIKE '%/' || pr.id::text || '/%'
    )
  ORDER BY c.position ASC
  LIMIT 1
) se ON TRUE
LEFT JOIN LATERAL (
  SELECT c.label
  FROM public.collections_reactions j
  INNER JOIN public.collections c ON c.id = j.collection_id AND c.deleted_at IS NULL
  WHERE p.element_type = 'Reaction'
    AND j.reaction_id  = p.element_id
    AND j.deleted_at   IS NULL
    AND EXISTS (
      SELECT 1 FROM pub_elem_roots pr
      WHERE c.ancestry LIKE '%/' || pr.id::text || '/%'
    )
  ORDER BY c.position ASC
  LIMIT 1
) re ON TRUE
WHERE p.deleted_at IS NULL
  AND p.state::text = 'completed'
  AND p.element_type IN ('Sample', 'Reaction')
