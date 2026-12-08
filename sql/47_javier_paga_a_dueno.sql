-- =====================================================================
-- AGUA INMACULADA · JAVIER LE PAGA DIRECTO A UN DUEÑO (07-dic-2026)
-- Cuando Javier entrega su dinero a Arqui/Carmen (no en ventanilla), el dueño
-- lo registra en su pestaña Javier y deja de aparecer como deuda en caja.
-- No entra al corte de ventanilla. Se puede correr más de una vez sin problema.
-- =====================================================================
create table if not exists public.pagos_javier (
  id bigint generated always as identity primary key,
  fecha timestamptz not null default now(),
  forma text not null check (forma in ('efectivo','transferencia')),
  monto numeric not null check (monto > 0),
  pur int not null default 0, alc int not null default 0,
  recibio uuid not null default auth.uid() references public.perfiles(id),
  notas text
);
alter table public.pagos_javier enable row level security;
drop policy if exists pagos_javier_ver on public.pagos_javier;
create policy pagos_javier_ver on public.pagos_javier for select to authenticated using (es_dueno());

create or replace function public.saldo_javier()
returns json
language plpgsql security definer set search_path = public as $$
declare
  v_desde timestamptz; v_cli bigint; r json;
begin
  if mi_rol() not in ('dueno','ventanilla','repartidor') then raise exception 'Sin permiso'; end if;
  select ((coalesce(texto, '2026-11-18'))::date)::timestamp at time zone 'America/Mexico_City' into v_desde
    from config where clave = 'javier_saldo_desde';
  v_desde := coalesce(v_desde, '2026-11-18 00:00 America/Mexico_City'::timestamptz);
  select id into v_cli from clientes where nombre = 'Javier (reparto)' limit 1;

  with ent as (   -- lo que Javier entregó y cobró (solo pedidos entregados por el repartidor, no por dueños)
    select pe.forma_pago_real f,
           sum(coalesce(pe.monto_cobrado, 0)) m,
           sum(pe.entregado_cantidad - least(coalesce(pe.alcalina, 0), pe.entregado_cantidad)) pur,
           sum(least(coalesce(pe.alcalina, 0), pe.entregado_cantidad)) alc,
           count(*) n
    from pedidos pe join perfiles pf on pf.id = pe.asignado_a
    where pe.estado = 'entregado' and pf.rol = 'repartidor' and pe.entregado_en >= v_desde
      and pe.forma_pago_real in ('efectivo','transferencia')
    group by 1
  ), pag as (     -- lo que ya pagó en ventanilla
    select v.forma_pago f, sum(d.importe) m,
           sum(d.cantidad) filter (where p.nombre <> 'Agua alcalina') pur,
           sum(d.cantidad) filter (where p.nombre = 'Agua alcalina') alc
    from ventas v join venta_detalle d on d.venta_id = v.id join productos p on p.id = d.producto_id
    where v.cliente_id = v_cli and not v.cancelada and v.fecha >= v_desde
      and v.forma_pago in ('efectivo','transferencia')
    group by 1
    union all
    select pj.forma, sum(pj.monto), sum(pj.pur), sum(pj.alc)   -- pagos que recibió un dueño directo
    from pagos_javier pj where pj.fecha >= v_desde group by 1
  )
  select json_build_object(
    'desde', v_desde,
    'cliente_id', v_cli,
    'efectivo', json_build_object(
       'cobrado', coalesce((select m from ent where f='efectivo'), 0),
       'pagado',  coalesce((select sum(m) from pag where f='efectivo'), 0),
       'pedidos', coalesce((select n from ent where f='efectivo'), 0),
       'pur', coalesce((select pur from ent where f='efectivo'), 0) - coalesce((select sum(pur) from pag where f='efectivo'), 0),
       'alc', coalesce((select alc from ent where f='efectivo'), 0) - coalesce((select sum(alc) from pag where f='efectivo'), 0)),
    'transferencia', json_build_object(
       'cobrado', coalesce((select m from ent where f='transferencia'), 0),
       'pagado',  coalesce((select sum(m) from pag where f='transferencia'), 0),
       'pedidos', coalesce((select n from ent where f='transferencia'), 0),
       'pur', coalesce((select pur from ent where f='transferencia'), 0) - coalesce((select sum(pur) from pag where f='transferencia'), 0),
       'alc', coalesce((select alc from ent where f='transferencia'), 0) - coalesce((select sum(alc) from pag where f='transferencia'), 0))
  ) into r;
  return r;
end $$;
grant execute on function public.saldo_javier to authenticated;

create or replace function public.recibir_pago_javier(p_forma text)
returns json language plpgsql security definer set search_path = public as $$
declare s json; v_debe numeric;
begin
  if not es_dueno() then raise exception 'Solo los dueños'; end if;
  if p_forma not in ('efectivo','transferencia') then raise exception 'Forma de pago no válida'; end if;
  s := saldo_javier();
  v_debe := (s->p_forma->>'cobrado')::numeric - (s->p_forma->>'pagado')::numeric;
  if v_debe < 1 then raise exception 'Javier no debe nada en %', p_forma; end if;
  insert into pagos_javier (forma, monto, pur, alc, notas)
  values (p_forma, v_debe, greatest((s->p_forma->>'pur')::int, 0), greatest((s->p_forma->>'alc')::int, 0),
          'Recibido directo por ' || coalesce((select nombre from perfiles where id = auth.uid()), 'dueño'));
  return json_build_object('ok', true, 'monto', v_debe);
end $$;
grant execute on function public.recibir_pago_javier to authenticated;

select 'Pago directo de Javier listo' as resultado;
