-- =====================================================================
-- AGUA INMACULADA · JAVIER PAGA EN CAJA TAMBIÉN EL EFECTIVO DE EMPRESAS (10-dic-2026)
-- Decisión de Arqui: al pagar en planta, a Javier le sale el TOTAL en efectivo:
-- lo de Real del Valle (domicilio y ventas en ruta) + lo que cobró en efectivo a
-- empresas. Las transferencias y el crédito de empresas no entran.
--  · El efectivo de empresas NO se vuelve a registrar como venta (ya es venta de
--    la empresa): entra a la caja del turno de ventanilla como "pago de Javier".
--  · El corte de ventanilla lo suma a lo esperado en el cajón.
--  · El corte de Javier (moto o camioneta) resta lo que ya pagó en caja.
-- Cuenta desde hoy (config javier_empresas_desde). Se puede correr más de una vez.
-- =====================================================================
insert into public.config (clave, texto, descripcion)
values ('javier_empresas_desde', '2026-12-10', 'Desde qué día Javier paga en caja el efectivo de empresas')
on conflict (clave) do nothing;

-- por si no se aplicaron completos el 47 o el 49
create table if not exists public.pagos_javier (
  id bigint generated always as identity primary key,
  fecha timestamptz not null default now(),
  forma text not null check (forma in ('efectivo','transferencia')),
  monto numeric not null check (monto > 0),
  pur int not null default 0, alc int not null default 0,
  recibio uuid references public.perfiles(id),
  notas text
);
alter table public.pagos_javier enable row level security;
drop policy if exists pagos_javier_ver on public.pagos_javier;
create policy pagos_javier_ver on public.pagos_javier for select to authenticated using (es_dueno());
alter table public.pagos_javier add column if not exists nue int not null default 0;
alter table public.pedidos add column if not exists nuevos int not null default 0;
alter table public.pedidos add column if not exists precio_nuevo numeric;
alter table public.pagos_javier add column if not exists origen text not null default 'domicilio';
alter table public.pagos_javier add column if not exists turno_id bigint references public.turnos(id);
alter table public.pagos_javier alter column recibio set default auth.uid();

create or replace function public.saldo_javier()
returns json
language plpgsql security definer set search_path = public as $$
declare
  v_desde timestamptz; v_cli bigint; r json; v_edesde timestamptz; v_ecob numeric; v_epag numeric;
begin
  if mi_rol() not in ('dueno','ventanilla','repartidor') then raise exception 'Sin permiso'; end if;
  select ((coalesce(texto, '2026-11-18'))::date)::timestamp at time zone 'America/Mexico_City' into v_desde
    from config where clave = 'javier_saldo_desde';
  v_desde := coalesce(v_desde, '2026-11-18 00:00 America/Mexico_City'::timestamptz);
  select id into v_cli from clientes where nombre = 'Javier (reparto)' limit 1;

  with ent as (   -- lo que Javier entregó y cobró (solo pedidos entregados por el repartidor, no por dueños)
    select pe.forma_pago_real f,
           sum(coalesce(pe.monto_cobrado, 0)) m,
           sum(pe.entregado_cantidad - least(coalesce(pe.alcalina, 0), pe.entregado_cantidad)
               - least(coalesce(pe.nuevos, 0), pe.entregado_cantidad - least(coalesce(pe.alcalina, 0), pe.entregado_cantidad))) pur,
           sum(least(coalesce(pe.alcalina, 0), pe.entregado_cantidad)) alc,
           sum(least(coalesce(pe.nuevos, 0), pe.entregado_cantidad - least(coalesce(pe.alcalina, 0), pe.entregado_cantidad))) nue,
           count(*) n
    from pedidos pe join perfiles pf on pf.id = pe.asignado_a
    where pe.estado = 'entregado' and pf.rol = 'repartidor' and pe.entregado_en >= v_desde
      and pe.forma_pago_real in ('efectivo','transferencia')
    group by 1
  ), pag as (     -- lo que ya pagó en ventanilla
    select v.forma_pago f, sum(d.importe) m,
           sum(d.cantidad) filter (where p.nombre not in ('Agua alcalina', 'Garrafón nuevo')) pur,
           sum(d.cantidad) filter (where p.nombre = 'Agua alcalina') alc,
           sum(d.cantidad) filter (where p.nombre = 'Garrafón nuevo') nue
    from ventas v join venta_detalle d on d.venta_id = v.id join productos p on p.id = d.producto_id
    where v.cliente_id = v_cli and not v.cancelada and v.fecha >= v_desde
      and v.forma_pago in ('efectivo','transferencia')
    group by 1
    union all
    select pj.forma, sum(pj.monto), sum(pj.pur), sum(pj.alc), sum(pj.nue)   -- pagos que recibió un dueño directo
    from pagos_javier pj where pj.fecha >= v_desde and coalesce(pj.origen, 'domicilio') = 'domicilio' group by 1
  )
  select json_build_object(
    'desde', v_desde,
    'cliente_id', v_cli,
    'efectivo', json_build_object(
       'cobrado', coalesce((select m from ent where f='efectivo'), 0),
       'pagado',  coalesce((select sum(m) from pag where f='efectivo'), 0),
       'pedidos', coalesce((select n from ent where f='efectivo'), 0),
       'pur', coalesce((select pur from ent where f='efectivo'), 0) - coalesce((select sum(pur) from pag where f='efectivo'), 0),
       'alc', coalesce((select alc from ent where f='efectivo'), 0) - coalesce((select sum(alc) from pag where f='efectivo'), 0),
       'nue', coalesce((select nue from ent where f='efectivo'), 0) - coalesce((select sum(nue) from pag where f='efectivo'), 0)),
    'transferencia', json_build_object(
       'cobrado', coalesce((select m from ent where f='transferencia'), 0),
       'pagado',  coalesce((select sum(m) from pag where f='transferencia'), 0),
       'pedidos', coalesce((select n from ent where f='transferencia'), 0),
       'pur', coalesce((select pur from ent where f='transferencia'), 0) - coalesce((select sum(pur) from pag where f='transferencia'), 0),
       'alc', coalesce((select alc from ent where f='transferencia'), 0) - coalesce((select sum(alc) from pag where f='transferencia'), 0),
       'nue', coalesce((select nue from ent where f='transferencia'), 0) - coalesce((select sum(nue) from pag where f='transferencia'), 0))
  ) into r;
  -- efectivo de empresas que Javier cobró y paga en caja (desde javier_empresas_desde)
  select ((coalesce(texto, '2026-12-10'))::date)::timestamp at time zone 'America/Mexico_City' into v_edesde from config where clave = 'javier_empresas_desde';
  v_edesde := coalesce(v_edesde, '2026-12-10 00:00 America/Mexico_City'::timestamptz);
  select coalesce(sum(v.total), 0) into v_ecob from ventas v join perfiles pf on pf.id = v.usuario_id
   where v.canal = 'empresa' and v.forma_pago = 'efectivo' and not v.cancelada and pf.rol = 'repartidor' and v.fecha >= v_edesde;
  select coalesce(sum(monto), 0) into v_epag from pagos_javier where origen = 'empresas' and forma = 'efectivo' and fecha >= v_edesde;
  r := (r::jsonb || jsonb_build_object('empresas', jsonb_build_object('cobrado', v_ecob, 'pagado', v_epag, 'desde', v_edesde)))::json;
  return r;
end $$;

create or replace function public.cobrar_a_javier(p_turno_id bigint, p_forma text)
returns json
language plpgsql security definer set search_path = public as $$
declare
  s json; v_debe numeric; v_pur int; v_alc int; v_nue int; v_gn bigint; v_items jsonb := '[]'::jsonb;
  v_rel bigint; v_ap bigint; v_venta bigint; v_total numeric; v_emp numeric := 0;
begin
  if mi_rol() not in ('dueno','ventanilla') then raise exception 'Solo ventanilla registra el pago de Javier'; end if;
  if p_forma not in ('efectivo','transferencia') then raise exception 'Forma de pago no válida'; end if;
  s := saldo_javier();
  if (s->>'cliente_id') is null then raise exception 'Falta el cliente "Javier (reparto)"'; end if;
  v_debe := (s->p_forma->>'cobrado')::numeric - (s->p_forma->>'pagado')::numeric;
  v_pur := greatest((s->p_forma->>'pur')::int, 0);
  v_alc := greatest((s->p_forma->>'alc')::int, 0);
  v_nue := greatest(coalesce((s->p_forma->>'nue')::int, 0), 0);
  if p_forma = 'efectivo' then v_emp := (s->'empresas'->>'cobrado')::numeric - (s->'empresas'->>'pagado')::numeric; end if;
  if v_debe < 1 and v_emp < 1 then raise exception 'Javier no debe nada en %', p_forma; end if;
  -- efectivo de empresas: entra a la caja de ventanilla (ya es venta de la empresa, no se vuelve a vender)
  if v_emp >= 1 then
    insert into pagos_javier (forma, monto, origen, turno_id, notas)
    values ('efectivo', v_emp, 'empresas', p_turno_id, 'Efectivo de empresas cobrado en caja por ' || coalesce((select nombre from perfiles where id = auth.uid()), 'ventanilla'));
  end if;
  if v_debe < 1 then return json_build_object('ok', true, 'venta_id', null, 'monto', v_emp, 'empresas', v_emp, 'domicilio', 0); end if;
  if v_pur + v_alc + v_nue = 0 then v_pur := 1; end if;  -- ajuste de dinero sin garrafones (por correcciones)

  select id into v_rel from productos where nombre = 'Relleno garrafón' limit 1;
  select id into v_ap  from productos where nombre = 'Agua alcalina' limit 1;
  if v_pur > 0 then v_items := v_items || jsonb_build_object('producto_id', v_rel, 'cantidad', v_pur); end if;
  if v_alc > 0 then v_items := v_items || jsonb_build_object('producto_id', v_ap,  'cantidad', v_alc); end if;
  select id into v_gn from productos where nombre = 'Garrafón nuevo' limit 1;
  if v_nue > 0 and v_gn is not null then v_items := v_items || jsonb_build_object('producto_id', v_gn, 'cantidad', v_nue); end if;

  v_venta := registrar_venta(p_turno_id, p_forma, v_items, (s->>'cliente_id')::bigint, 'repartidor');

  -- el total debe ser exactamente lo que Javier cobró (por si algún pedido tuvo otro precio)
  select total into v_total from ventas where id = v_venta;
  if abs(v_total - v_debe) >= 0.01 then
    update venta_detalle d set importe = round(d.importe * v_debe / nullif(v_total, 0), 2),
           precio_unitario = round(d.importe * v_debe / nullif(v_total, 0) / d.cantidad, 2)
     where d.venta_id = v_venta;
    update ventas set total = (select sum(importe) from venta_detalle where venta_id = v_venta) where id = v_venta;
  end if;
  return json_build_object('ok', true, 'venta_id', v_venta, 'monto', v_debe + greatest(v_emp, 0), 'empresas', greatest(v_emp, 0), 'domicilio', v_debe);
end $$;

create or replace function public.recibir_pago_javier(p_forma text)
returns json language plpgsql security definer set search_path = public as $$
declare s json; v_debe numeric; v_emp numeric := 0;
begin
  if not es_dueno() then raise exception 'Solo los dueños'; end if;
  if p_forma not in ('efectivo','transferencia') then raise exception 'Forma de pago no válida'; end if;
  s := saldo_javier();
  v_debe := (s->p_forma->>'cobrado')::numeric - (s->p_forma->>'pagado')::numeric;
  if p_forma = 'efectivo' then v_emp := (s->'empresas'->>'cobrado')::numeric - (s->'empresas'->>'pagado')::numeric; end if;
  if v_debe < 1 and v_emp < 1 then raise exception 'Javier no debe nada en %', p_forma; end if;
  if v_emp >= 1 then
    insert into pagos_javier (forma, monto, origen, notas) values ('efectivo', v_emp, 'empresas',
      'Efectivo de empresas recibido directo por ' || coalesce((select nombre from perfiles where id = auth.uid()), 'dueño'));
  end if;
  if v_debe < 1 then return json_build_object('ok', true, 'monto', v_emp); end if;
  insert into pagos_javier (forma, monto, pur, alc, nue, notas)
  values (p_forma, v_debe, greatest((s->p_forma->>'pur')::int, 0), greatest((s->p_forma->>'alc')::int, 0), greatest(coalesce((s->p_forma->>'nue')::int, 0), 0),
          'Recibido directo por ' || coalesce((select nombre from perfiles where id = auth.uid()), 'dueño'));
  return json_build_object('ok', true, 'monto', v_debe + greatest(v_emp, 0));
end $$;

-- Para el corte de ventanilla: efectivo de Javier que entró a la caja de este turno
create or replace function public.efectivo_javier_turno(p_turno_id bigint)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(monto), 0) from pagos_javier where turno_id = p_turno_id and forma = 'efectivo';
$$;
grant execute on function public.efectivo_javier_turno to authenticated;

-- Corte de ventanilla: suma el efectivo de empresas que pagó Javier
do $$
declare r record; d text; n int := 0;
begin
  for r in select p.oid from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'cerrar_turno' loop
    d := pg_get_functiondef(r.oid);
    if position('efectivo_javier_turno' in d) = 0 then
      d := regexp_replace(d, 'v_esperado\s*:=\s*t\.caja_inicial\s*\+\s*v_ef\s*-\s*v_gastos\s*;', 'v_esperado := t.caja_inicial + v_ef - v_gastos + efectivo_javier_turno(p_turno_id);');
      if position('efectivo_javier_turno' in d) > 0 then execute d; n := n + 1;
      else raise notice 'cerrar_turno (%): no encontré la línea del esperado; revisar', r.oid; end if;
    else n := n + 1; end if;
  end loop;
  raise notice 'Corte de ventanilla ajustado: % versión(es)', n;
end $$;

-- Corte de Javier: lo cobrado en efectivo (empresas + domicilio) menos lo que ya pagó en caja o a un dueño
create or replace function public.cerrar_turno_reparto(p_turno_id bigint, p_regreso_llenos integer, p_regreso_vacios integer, p_efectivo_contado numeric, p_notas text default null)
returns json language plpgsql security definer set search_path = public as $$
declare
  t turnos%rowtype;
  v_cargados int; v_entregados int := 0; v_vacios int := 0;
  v_ef numeric := 0; v_tr numeric := 0; v_pagado numeric := 0; v_esperado numeric; v_pend int := 0;
  v_dif_llenos int; v_dif_vacios int; v_cli bigint;
  e_ef numeric := 0; e_tr numeric := 0; p_ef numeric := 0; p_tr numeric := 0; p_q int := 0;
begin
  select * into t from turnos where id = p_turno_id;
  if not found or t.estado <> 'abierto' or t.tipo not in ('camioneta','moto') then raise exception 'El turno de reparto no está abierto'; end if;
  if t.usuario_id <> auth.uid() and not es_dueno() then raise exception 'El turno no es tuyo'; end if;
  select id into v_cli from clientes where nombre = 'Javier (reparto)' limit 1;

  select coalesce(sum(garrafones), 0) into v_cargados from cargas where turno_id = p_turno_id;
  select coalesce(sum(llenos + nuevos), 0), coalesce(sum(vacios), 0) into v_entregados, v_vacios from entregas where turno_id = p_turno_id;
  -- empresas (contado)
  select coalesce(sum(total) filter (where forma_pago = 'efectivo'), 0), coalesce(sum(total) filter (where forma_pago = 'transferencia'), 0)
    into e_ef, e_tr from ventas where turno_id = p_turno_id and canal = 'empresa' and not cancelada;
  -- domicilio y ventas en ruta
  select coalesce(sum(entregado_cantidad), 0),
         coalesce(sum(monto_cobrado) filter (where forma_pago_real = 'efectivo'), 0),
         coalesce(sum(monto_cobrado) filter (where forma_pago_real = 'transferencia'), 0)
    into p_q, p_ef, p_tr from pedidos where turno_id = p_turno_id and estado = 'entregado';
  v_entregados := v_entregados + p_q;
  v_ef := e_ef + p_ef; v_tr := e_tr + p_tr;
  -- lo que ya pagó en efectivo durante su turno: en ventanilla (venta a Javier o efectivo de empresas) o a un dueño
  select coalesce(sum(v.total), 0) into v_pagado from ventas v
   where v.cliente_id = v_cli and v.forma_pago = 'efectivo' and not v.cancelada and v.fecha >= t.abierto_en and v.fecha <= now();
  v_pagado := v_pagado + (select coalesce(sum(monto), 0) from pagos_javier where forma = 'efectivo' and fecha >= t.abierto_en and fecha <= now());
  -- antes del 10-dic el efectivo de empresas se entregaba directo a Arqui: no se espera en el cajón de Javier
  if t.abierto_en < (select ((coalesce(texto, '2026-12-10'))::date)::timestamp at time zone 'America/Mexico_City' from config where clave = 'javier_empresas_desde') then
    v_pagado := v_pagado + e_ef;
  end if;
  select count(*) into v_pend from pedidos where estado = 'pendiente' and creado_en <= now();
  v_esperado := t.caja_inicial + v_ef - v_pagado;
  v_dif_llenos := coalesce(p_regreso_llenos, 0) - (v_cargados - v_entregados);
  v_dif_vacios := case when t.tipo = 'camioneta' then coalesce(p_regreso_vacios, 0) - v_vacios else null end;

  update turnos set cerrado_en = now(), estado = 'cerrado',
    regreso_llenos = p_regreso_llenos, regreso_vacios = p_regreso_vacios,
    entregados = v_entregados, vacios_recogidos = v_vacios,
    diferencia_llenos = v_dif_llenos, diferencia_vacios = v_dif_vacios,
    cobrado_efectivo = v_ef, cobrado_transferencia = v_tr, pagado_ventanilla = v_pagado,
    efectivo_contado = p_efectivo_contado, efectivo_esperado = v_esperado,
    diferencia_caja = p_efectivo_contado - v_esperado, pedidos_pendientes = v_pend,
    garrafones_vendidos = v_entregados, notas_cierre = p_notas
  where id = p_turno_id;

  return json_build_object('tipo', t.tipo, 'cargados', v_cargados, 'entregados', v_entregados,
    'regreso_llenos', p_regreso_llenos, 'diferencia_llenos', v_dif_llenos,
    'vacios_recogidos', v_vacios, 'regreso_vacios', p_regreso_vacios, 'diferencia_vacios', v_dif_vacios,
    'cobrado_efectivo', v_ef, 'cobrado_transferencia', v_tr, 'pagado_ventanilla', v_pagado,
    'caja_inicial', t.caja_inicial, 'efectivo_esperado', v_esperado, 'efectivo_contado', p_efectivo_contado,
    'diferencia_caja', p_efectivo_contado - v_esperado, 'pedidos_pendientes', v_pend);
end $$;

select 'Javier paga en caja empresas + domicilio' as resultado;
-- reenvío robusto 10-dic
