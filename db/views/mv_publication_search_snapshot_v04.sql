-- v04: v03 plus the columns the publication page needs so that it runs on
-- this one view, and a 6-hour delta window (v03: 12 hours).
--
--   molecule_archive       Sample whose tag carries an x-vial number (the
--                          Molecule Archive data type).
--   compound_provided_by,  Compound Platform details of such a sample, from
--   compound_group         compound_open_data_caches (RefreshCompoundOpenDataJob
--                          fills it, so run that job before the refresh).
--   user_label_ids         label ids stored on the publication; the public-only
--                          rule is applied where the column is read.
--
-- The x-vial number and the labels can still change after publication, so a
-- snapshot row catches up at the next refresh; the delta view covers the last
-- 6 hours live. Everything else is v03 verbatim; see
-- mv_publication_search_snapshot_v03.sql for why the aggregates are
-- MATERIALIZED CTEs. The SELECT list must stay byte-identical to
-- v_publication_search_delta_v04.sql: v_publication_search does `SELECT *` over
-- both.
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
  COALESCE(o.ana_count, 0)                                     AS ana_count,
  -- Molecule Archive data type: a Sample whose tag carries an x-vial number,
  -- i.e. a physical sample. One index probe per row on element_tags.taggable_id.
  (p.element_type = 'Sample' AND EXISTS (
    SELECT 1 FROM public.element_tags et
    WHERE et.taggable_type = 'Sample'
      AND et.taggable_id   = p.element_id
      AND COALESCE(et.taggable_data -> 'xvial' ->> 'num', '') <> ''
  ))                                                           AS molecule_archive,
  cd.provided_by                                               AS compound_provided_by,
  cd.group_name                                                AS compound_group,
  -- Label ids stored on the publication (taggable_data.user_labels). This may
  -- include other users' private labels: the public-only rule is applied where
  -- the column is read, against user_labels at query time, so a label made
  -- private or deleted drops out at once rather than at the next refresh.
  ARRAY(
    SELECT lbl.id::int
    FROM jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(p.taggable_data -> 'user_labels') = 'array'
           THEN p.taggable_data -> 'user_labels' ELSE '[]'::jsonb END
    ) AS lbl(id)
    WHERE lbl.id ~ '^\d+$'
  )                                                            AS user_label_ids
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
-- Compound Platform details of a Molecule Archive sample, from the local copy
-- RefreshCompoundOpenDataJob keeps in compound_open_data_caches. The newest
-- record wins when an x-vial number has several (x_id, then id, break ties so
-- the pick matches the live lookup in RepoSearchFacetHelpers). Only these public fields are
-- copied; the rest of x_data is shown to allow-listed users only.
LEFT JOIN LATERAL (
  SELECT NULLIF(cod.x_data ->> 'provided_by', '') AS provided_by,
         NULLIF(cod.x_data ->> 'group', '')       AS group_name
  FROM public.element_tags et
  INNER JOIN public.compound_open_data_caches cod
    ON cod.x_data ->> 'xid' = et.taggable_data -> 'xvial' ->> 'num'
  WHERE p.element_type   = 'Sample'
    AND et.taggable_type = 'Sample'
    AND et.taggable_id   = p.element_id
  ORDER BY cod.x_created_at DESC NULLS LAST, cod.x_id DESC NULLS LAST, cod.id DESC
  LIMIT 1
) cd ON TRUE
WHERE p.deleted_at IS NULL
  AND p.state::text = 'completed'
  AND p.element_type IN ('Sample', 'Reaction')
