-- =====================================================================
-- AGUA INMACULADA · VENTAS "ESPINOZA AGUA / HIELO" SIN CLIENTE (07-dic-2026)
--  1) Toda venta con productos "Espinoza Agua" o "Espinoza Hielo" que quedó sin
--     cliente (público en general) se asigna a Construcciones Espinosa.
--  2) Las de esas que se guardaron como TRANSFERENCIA pasan a CRÉDITO (Espinosa
--     siempre paga a crédito). Si el turno ya cerró, se ajusta su total de
--     transferencias (el efectivo no cambia). Las de EFECTIVO no se tocan.
--  3) Se desactivan esos dos productos: desde ahora ventanilla elige al cliente
--     Construcciones Espinosa y vende Relleno/Hielo normal (su precio especial
--     y el crédito se ponen solos).
-- Se puede correr más de una vez sin problema.
-- =====================================================================
do $$
declare v_cli bigint; n int; r record; v_asig int := 0; v_cred int := 0;
begin
  select count(*), min(id) into n, v_cli from clientes where activo and nombre ilike '%construcciones espino%';
  if n <> 1 then raise exception 'Encontré % clientes "Construcciones Espinosa" activos; no se cambió nada', n; end if;

  for r in
    select distinct v.id, v.forma_pago, v.total, v.turno_id from ventas v
    join venta_detalle d on d.venta_id = v.id join productos p on p.id = d.producto_id
    where v.cliente_id is null and not v.cancelada and p.nombre in ('Espinoza Agua', 'Espinoza Hielo')
  loop
    update ventas set cliente_id = v_cli,
      forma_pago = case when forma_pago = 'transferencia' then 'credito' else forma_pago end,
      notas = concat_ws(' · ', nullif(notas, ''), 'Asignada a Construcciones Espinosa' ||
              case when r.forma_pago = 'transferencia' then ' y pasada de transferencia a crédito' else '' end || ' (07-dic)')
    where id = r.id;
    v_asig := v_asig + 1;
    if r.forma_pago = 'transferencia' then
      v_cred := v_cred + 1;
      update turnos set ventas_transferencia = greatest(coalesce(ventas_transferencia, 0) - r.total, 0)
       where id = r.turno_id and estado = 'cerrado' and tipo = 'planta';
    end if;
  end loop;

  update productos set activo = false where nombre in ('Espinoza Agua', 'Espinoza Hielo');
  raise notice 'Ventas asignadas a Construcciones Espinosa: % · pasadas a crédito: %', v_asig, v_cred;
end $$;

select v.forma_pago, count(*), sum(v.total) from ventas v
 where v.cliente_id = (select id from clientes where activo and nombre ilike '%construcciones espino%') and not v.cancelada
 group by 1;
