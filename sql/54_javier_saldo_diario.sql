-- =====================================================================
-- AGUA INMACULADA · "PAGAR EN CAJA" SE REINICIA CADA DÍA (11-dic-2026)
-- Lo que Javier debe en caja cuenta solo el día de hoy: un error de un día
-- (por ejemplo cruzar efectivo/transferencia) ya no pasa al siguiente.
-- Lo que no pague un día queda como faltante en el corte de su turno.
-- =====================================================================
do $$
declare d text; hoy text := '(date_trunc(''day'', now() at time zone ''America/Mexico_City'') at time zone ''America/Mexico_City'')';
begin
  d := pg_get_functiondef('public.saldo_javier()'::regprocedure);
  if position('date_trunc(''day''' in d) = 0 then
    d := replace(d, 'v_desde := coalesce(v_desde, ''2026-11-18 00:00 America/Mexico_City''::timestamptz);',
                    'v_desde := greatest(coalesce(v_desde, ''2026-11-18 00:00 America/Mexico_City''::timestamptz), ' || hoy || ');');
    d := replace(d, 'v_edesde := coalesce(v_edesde, ''2026-12-10 00:00 America/Mexico_City''::timestamptz);',
                    'v_edesde := greatest(coalesce(v_edesde, ''2026-12-10 00:00 America/Mexico_City''::timestamptz), ' || hoy || ');');
    if (length(d) - length(replace(d, 'date_trunc(''day''', ''))) / length('date_trunc(''day''') <> 2 then
      raise exception 'No pude ajustar saldo_javier';
    end if;
    execute d;
  end if;
end $$;

select saldo_javier()->>'desde' as cuenta_desde;
