-- v03: reads the local copy only. RefreshCompoundOpenDataJob syncs the Compound
-- Platform's foreign table into compound_open_data_caches, so no request reaches
-- the remote server any more. p_allow no longer changes the result; it stays so
-- existing callers (`com_xvial(true)`) keep working.
--
-- The result columns are spelled out rather than borrowing a row type: v02
-- returned the type of compound_open_data_locals, which is gone, and the cache's
-- own id / synced_at columns stay out of the joins that use this function.
--
-- Plain SQL and STABLE so the planner can inline the call and use the cache
-- table's indexes; the plpgsql v02 was an opaque scan of the whole set.
CREATE OR REPLACE FUNCTION public.com_xvial(p_allow boolean DEFAULT false)
 RETURNS TABLE (
   x_id integer,
   x_sample_id integer,
   x_data jsonb,
   x_created_at timestamp without time zone,
   x_updated_at timestamp without time zone,
   x_inchikey character varying,
   x_sum_formular character varying,
   x_cano_smiles character varying,
   x_external_label character varying,
   x_short_label character varying,
   x_name character varying,
   x_stereo jsonb
 )
 LANGUAGE sql
 STABLE
AS $function$
  SELECT c.x_id, c.x_sample_id, c.x_data, c.x_created_at, c.x_updated_at, c.x_inchikey,
         c.x_sum_formular, c.x_cano_smiles, c.x_external_label, c.x_short_label, c.x_name, c.x_stereo
  FROM compound_open_data_caches c;
$function$
