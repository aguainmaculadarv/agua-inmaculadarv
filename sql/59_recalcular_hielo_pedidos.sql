-- =====================================================================
-- AGUA INMACULADA · PEDIDOS CON HIELO QUE QUEDARON COMO GARRAFÓN (16-dic-2026)
-- Pedidos que traen "Hielo chico" / "Hielo grande" en marcas pero se guardaron
-- sin las columnas de hielo (el hielo se contó como garrafón o se perdió).
-- Requiere el SQL 55. Se puede correr más de una vez.
-- =====================================================================
do $$
declare r record; v_h int; v_g int; n int := 0;
begin
  for r in select * from pedidos
           where marcas ?| array['Hielo chico','Hielo grande'] and estado <> 'cancelado'
             and (hielo_chico + hielo_grande) <> coalesce((marcas->>'Hielo chico')::int, 0) + coalesce((marcas->>'Hielo grande')::int, 0)
  loop
    v_h := coalesce((r.marcas->>'Hielo chico')::int, 0) + coalesce((r.marcas->>'Hielo grande')::int, 0);
    v_g := coalesce((select sum((value)::int) from jsonb_each_text(r.marcas) where key not in ('Hielo chico','Hielo grande') and value ~ '^\d{1,3}$'), 0);
    -- el trigger pedido_nuevos pone columnas de hielo, cantidad y (si está entregado) el monto
    update pedidos set marcas = r.marcas,
      entregado_cantidad = case when estado = 'entregado' then least(coalesce(entregado_cantidad, v_g), v_g) else entregado_cantidad end
     where id = r.id;
    n := n + 1;
  end loop;
  raise notice 'Pedidos con hielo recalculados: %', n;
end $$;

select id, nombre, cantidad, entregado_cantidad, hielo_chico, hielo_grande, monto_cobrado, estado
  from pedidos where marcas ?| array['Hielo chico','Hielo grande'] order by id desc limit 20;
