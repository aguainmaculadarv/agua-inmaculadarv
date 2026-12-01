-- =====================================================================
-- AGUA INMACULADA · CORREGIR PAGO DE PIPA DEL 30-NOV (30-nov-2026)
-- Yara registró la pipa como pagada toda del cajón, pero fueron $700 del cajón
-- y $1,000 del sobre. Se ajusta el gasto del cajón a $700 y se agrega un abono
-- de $1,000 del sobre. Si su turno ya cerró, se recalcula su corte.
-- Solo actúa si encuentra exactamente una pipa así; si no, no cambia nada.
-- =====================================================================
do $$
declare v_n int; a pipa_abonos%rowtype; t turnos%rowtype;
begin
  select count(*) into v_n from pipa_abonos ab join pipas p on p.id = ab.pipa_id
   where ab.origen = 'caja' and ab.monto = 1700 and p.costo = 1700
     and ab.fecha >= '2026-11-30 00:00 America/Mexico_City' and ab.fecha < '2026-12-01 00:00 America/Mexico_City';
  if v_n <> 1 then raise exception 'Encontré % pagos de pipa de $1,700 del cajón el 30-nov; no se cambió nada', v_n; end if;
  select ab.* into a from pipa_abonos ab join pipas p on p.id = ab.pipa_id
   where ab.origen = 'caja' and ab.monto = 1700 and p.costo = 1700
     and ab.fecha >= '2026-11-30 00:00 America/Mexico_City' and ab.fecha < '2026-12-01 00:00 America/Mexico_City';

  update pipa_abonos set monto = 700, notas = concat_ws(' · ', nullif(notas, ''), 'Corregido: $700 del cajón (antes $1,700)') where id = a.id;
  update gastos set monto = 700, descripcion = descripcion || ' (corregido: $700 cajón + $1,000 sobre)' where id = a.gasto_id;
  insert into pipa_abonos (pipa_id, fecha, monto, origen, turno_id, usuario_id, notas)
  values (a.pipa_id, a.fecha, 1000, 'sobre', a.turno_id, a.usuario_id, 'Corrección: $1,000 pagados del sobre');

  select * into t from turnos where id = a.turno_id;
  if found and t.estado = 'cerrado' then
    update turnos set gastos_caja = gastos_caja - 1000,
      efectivo_esperado = efectivo_esperado + 1000,
      diferencia_caja = efectivo_contado - (efectivo_esperado + 1000),
      notas_cierre = concat_ws(' · ', nullif(notas_cierre, ''), 'Corte recalculado: pipa $700 del cajón y $1,000 del sobre')
    where id = t.id;
    raise notice 'Turno % ya cerrado: corte recalculado', t.id;
  end if;
end $$;

select p.id, p.costo, ab.origen, ab.monto from pipas p join pipa_abonos ab on ab.pipa_id = p.id
 where ab.fecha >= '2026-11-30 00:00 America/Mexico_City' order by ab.id;
