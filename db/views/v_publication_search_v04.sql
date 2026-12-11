-- v04: 6-hour window, in lockstep with v_publication_search_delta_v04.sql.
SELECT * FROM public.mv_publication_search_snapshot
WHERE published_at IS NULL
   OR published_at < now() - interval '6 hours'
UNION ALL
SELECT * FROM public.v_publication_search_delta
