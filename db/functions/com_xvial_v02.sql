CREATE OR REPLACE FUNCTION public.com_xvial(p_allow boolean DEFAULT false)
 RETURNS SETOF compound_open_data_locals
 LANGUAGE plpgsql
AS $function$
begin
	if p_allow IS false then
		return QUERY SELECT compound_open_data_locals.* FROM compound_open_data_locals;
	elsif EXISTS(select * from to_regclass('compound_open_data') where to_regclass is not null) then
		-- compound_open_data is usually a foreign table (Compound Platform).
		-- Its presence in the catalog does not guarantee it can be read: a
		-- missing FDW user mapping or an unreachable remote server raises at
		-- query time. Degrade to the (empty) local view so callers keep working
		-- without the x-vial decoration instead of failing the whole request.
		BEGIN
			RETURN QUERY SELECT compound_open_data.* FROM compound_open_data;
		EXCEPTION WHEN OTHERS THEN
			RAISE WARNING 'com_xvial: compound_open_data unreadable (%), falling back to local view', SQLERRM;
			RETURN QUERY SELECT compound_open_data_locals.* FROM compound_open_data_locals;
		END;
	else
	   return QUERY SELECT compound_open_data_locals.* FROM compound_open_data_locals;
    end if;
END
$function$
