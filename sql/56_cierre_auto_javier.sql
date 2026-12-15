-- =====================================================================
-- AGUA INMACULADA · CIERRE AUTOMÁTICO DEL TURNO DE JAVIER AL PAGAR (14-dic-2026)
-- Cuando ventanilla le cobra a Javier y queda al corriente (efectivo y
-- transferencias, Real del Valle y empresas), se cierran solos sus turnos de
-- reparto abiertos (moto y camioneta). El corte queda en ceros porque ya pagó
-- en caja; los garrafones se dan por cuadrados ("Cerrado automático").
-- Se puede correr más de una vez sin problema.
-- =====================================================================
create or replace function public.cerrar_turnos_javier_si_al_corriente()
returns json language plpgsql security definer set search_path = public as $$
declare
  s json; d_ef numeric; d_tr numeric; d_emp numeric; t record; n int := 0;
  v_cargados int; v_ent int; v_vac int; e_ef numeric; e_tr numeric; p_q int; p_ef numeric; p_tr numeric;
  v_ef numeric; v_tr numeric; v_pag numeric; v_cli bigint; v_esp numeric;
begin
  if mi_rol() not in ('dueno','ventanilla') then raise exception 'Solo ventanilla o dueños'; end if;
  s := saldo_javier();
  d_ef := (s->'efectivo'->>'cobrado')::numeric - (s->'efectivo'->>'pagado')::numeric;
  d_tr := (s->'transferencia'->>'cobrado')::numeric - (s->'transferencia'->>'pagado')::numeric;
  d_emp := coalesce((s->'empresas'->>'cobrado')::numeric - (s->'empresas'->>'pagado')::numeric, 0);
  if d_ef >= 1 or d_tr >= 1 or d_emp >= 1 then
    return json_build_object('cerrados', 0, 'pendiente', true, 'efectivo', greatest(d_ef, 0) + greatest(d_emp, 0), 'transferencia', greatest(d_tr, 0));
  end if;
  select id into v_cli from clientes where nombre = 'Javier (reparto)' limit 1;

  for t in select tu.* from turnos tu join perfiles pf on pf.id = tu.usuario_id
           where tu.estado = 'abierto' and tu.tipo in ('moto','camioneta') and pf.rol = 'repartidor'
  loop
    select coalesce(sum(garrafones), 0) into v_cargados from cargas where turno_id = t.id;
    select coalesce(sum(llenos + nuevos), 0), coalesce(sum(vacios), 0) into v_ent, v_vac from entregas where turno_id = t.id;
    select coalesce(sum(total) filter (where forma_pago = 'efectivo'), 0), coalesce(sum(total) filter (where forma_pago = 'transferencia'), 0)
      into e_ef, e_tr from ventas where turno_id = t.id and canal = 'empresa' and not cancelada;
    select coalesce(sum(entregado_cantidad), 0), coalesce(sum(monto_cobrado) filter (where forma_pago_real = 'efectivo'), 0),
           coalesce(sum(monto_cobrado) filter (where forma_pago_real = 'transferencia'), 0)
      into p_q, p_ef, p_tr from pedidos where turno_id = t.id and estado = 'entregado';
    v_ent := v_ent + p_q; v_ef := e_ef + p_ef; v_tr := e_tr + p_tr;
    select coalesce(sum(v.total), 0) into v_pag from ventas v
     where v.cliente_id = v_cli and v.forma_pago = 'efectivo' and not v.cancelada and v.fecha >= t.abierto_en;
    v_pag := v_pag + (select coalesce(sum(monto), 0) from pagos_javier where forma = 'efectivo' and fecha >= t.abierto_en);
    v_esp := t.caja_inicial;   -- ya pagó todo en caja: solo se queda con su caja inicial (cambio)

    update turnos set cerrado_en = now(), estado = 'cerrado',
      regreso_llenos = greatest(v_cargados - v_ent, 0), regreso_vacios = v_vac,
      entregados = v_ent, vacios_recogidos = v_vac, diferencia_llenos = 0,
      diferencia_vacios = case when t.tipo = 'camioneta' then 0 else null end,
      cobrado_efectivo = v_ef, cobrado_transferencia = v_tr, pagado_ventanilla = v_pag,
      efectivo_contado = v_esp, efectivo_esperado = v_esp, diferencia_caja = 0,
      pedidos_pendientes = (select count(*) from pedidos where estado = 'pendiente'),
      garrafones_vendidos = v_ent,
      notas_cierre = concat_ws(' · ', nullif(notas_cierre, ''), 'Cerrado automático al pagar en caja (' ||
        coalesce((select nombre from perfiles where id = auth.uid()), 'ventanilla') || ', ' || to_char(now() at time zone 'America/Mexico_City', 'HH24:MI') || ')')
    where id = t.id;
    n := n + 1;
  end loop;
  return json_build_object('cerrados', n, 'pendiente', false);
end $$;
grant execute on function public.cerrar_turnos_javier_si_al_corriente to authenticated;

select 'Cierre automático de Javier listo' as resultado;
