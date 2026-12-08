-- =====================================================================
-- AGUA INMACULADA · DUEÑO MARCA ENTREGAS A NOMBRE DE JAVIER (07-dic-2026)
-- Para cuando el teléfono de Javier no funciona: el dueño marca el pedido como
-- entregado POR el repartidor. Queda a nombre de Javier, así sale en su
-- "Pagar en caja" y en la pestaña Javier de ventanilla para que pague.
-- =====================================================================
create or replace function public.entregar_pedido_por(
  p_pedido_id bigint, p_cantidad int, p_forma_pago text, p_repartidor uuid default null
) returns numeric
language plpgsql security definer set search_path = public as $$
declare v_p pedidos%rowtype; v_rep uuid; v_turno bigint; v_q int; v_monto numeric;
begin
  if not es_dueno() then raise exception 'Solo los dueños'; end if;
  if p_forma_pago not in ('efectivo','transferencia') then raise exception 'Forma de pago no válida'; end if;
  v_rep := coalesce(p_repartidor, (select id from perfiles where rol = 'repartidor' and activo order by creado_en limit 1));
  if v_rep is null then raise exception 'No encontré al repartidor'; end if;
  select * into v_p from pedidos where id = p_pedido_id for update;
  if not found or v_p.estado <> 'pendiente' then raise exception 'El pedido ya no está pendiente'; end if;
  v_q := coalesce(p_cantidad, v_p.cantidad);
  if v_q < 1 then raise exception 'Cantidad no válida'; end if;
  select id into v_turno from turnos where usuario_id = v_rep and estado = 'abierto' and tipo in ('moto','camioneta') order by id desc limit 1;
  v_monto := (v_q - least(coalesce(v_p.alcalina, 0), v_q)) * v_p.precio_unitario
           + least(coalesce(v_p.alcalina, 0), v_q) * coalesce(v_p.precio_alcalina, v_p.precio_unitario);
  update pedidos set estado = 'entregado', entregado_en = now(), entregado_cantidad = v_q,
    forma_pago_real = p_forma_pago, monto_cobrado = v_monto, turno_id = coalesce(v_turno, turno_id), asignado_a = v_rep,
    notas = concat_ws(' · ', nullif(notas, ''), format('Marcado entregado por %s a nombre del repartidor (%s)',
      coalesce((select nombre from perfiles where id = auth.uid()), 'dueño'), to_char(now() at time zone 'America/Mexico_City', 'DD/MM HH24:MI')))
  where id = p_pedido_id;
  return v_monto;
end $$;
grant execute on function public.entregar_pedido_por to authenticated;

select 'Entregar a nombre de Javier listo' as resultado;
