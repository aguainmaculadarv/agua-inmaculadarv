-- =====================================================================
-- AGUA INMACULADA · EDITAR COMPRAS DE INSUMOS (14-dic-2026)
-- Los dueños pueden corregir una compra ya capturada (artículo, cantidad,
-- monto, descripción, proveedor). Se quita la entrada de inventario anterior
-- y se pone la nueva, para que la existencia quede bien.
-- Se puede correr más de una vez.
-- =====================================================================
create or replace function public.editar_compra(
  p_gasto_id bigint, p_articulo_id bigint, p_cantidad numeric, p_monto numeric,
  p_descripcion text default null, p_proveedor text default null
) returns json language plpgsql security definer set search_path = public as $$
declare g gastos%rowtype; m record; v_desc text;
begin
  if not es_dueno() then raise exception 'Solo los dueños pueden editar compras'; end if;
  select * into g from gastos where id = p_gasto_id for update;
  if not found then raise exception 'Compra no encontrada'; end if;
  if p_monto is null or p_monto < 0 then raise exception 'Monto no válido'; end if;
  if p_articulo_id is not null and coalesce(p_cantidad, 0) <= 0 then raise exception 'Escribe la cantidad de piezas'; end if;
  if p_articulo_id is not null and not exists (select 1 from articulos where id = p_articulo_id) then raise exception 'Artículo no encontrado'; end if;

  -- quitar la entrada anterior del inventario
  for m in select * from movimientos where gasto_id = g.id and tipo = 'entrada' loop
    update articulos set existencia = existencia - m.cantidad where id = m.articulo_id;
    delete from movimientos where id = m.id;
  end loop;

  v_desc := coalesce(nullif(trim(p_descripcion), ''), (select nombre from articulos where id = p_articulo_id), g.descripcion);
  update gastos set articulo_id = p_articulo_id, cantidad = p_cantidad, monto = p_monto, descripcion = v_desc,
    proveedor = coalesce(nullif(trim(p_proveedor), ''), proveedor),
    categoria = coalesce((select case when tipo in ('insumo','garrafon','hielo','limpieza','sanitizacion') then tipo end from articulos where id = p_articulo_id), categoria)
  where id = g.id;

  -- poner la entrada nueva (la existencia la suma el trigger de movimientos)
  if p_articulo_id is not null and p_cantidad > 0 then
    insert into movimientos (articulo_id, tipo, cantidad, motivo, gasto_id, turno_id, usuario_id, fecha)
    values (p_articulo_id, 'entrada', p_cantidad, 'Compra: ' || v_desc, g.id, g.turno_id, g.usuario_id, g.fecha);
    if p_monto > 0 then update articulos set costo_unitario = round(p_monto / p_cantidad, 4) where id = p_articulo_id; end if;
  end if;
  return json_build_object('ok', true);
end $$;
grant execute on function public.editar_compra to authenticated;

select 'Editar compras listo' as resultado;
