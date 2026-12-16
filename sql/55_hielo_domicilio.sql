-- =====================================================================
-- AGUA INMACULADA · HIELO A DOMICILIO EN PEDIDOS (14-dic-2026)
-- Por la liga y en Pedidos se puede pedir Hielo chico 3 kg ($28) y Hielo grande
-- 5 kg ($38). Va en las marcas con su nombre; no cuenta como garrafón
-- (se puede pedir solo hielo). Se cobra a su precio al entregar, en Pagar en
-- caja y en el cobro a Javier. Se puede correr más de una vez sin problema.
-- =====================================================================
alter table public.pedidos add column if not exists hielo_chico int not null default 0;
alter table public.pedidos add column if not exists hielo_grande int not null default 0;
alter table public.pedidos add column if not exists precio_hielo_chico numeric;
alter table public.pedidos add column if not exists precio_hielo_grande numeric;
-- un pedido puede ser solo de hielo (0 garrafones)
alter table public.pedidos drop constraint if exists pedidos_cantidad_check;
alter table public.pedidos add constraint pedidos_cantidad_check check (cantidad >= 0);
update public.productos set precio_domicilio = 28 where nombre = 'Hielo chico';
update public.productos set precio_domicilio = 38 where nombre = 'Hielo grande';

-- Cuenta garrafones nuevos y hielo de las marcas; corrige el monto al entregar
create or replace function public.pedido_nuevos()
returns trigger language plpgsql security definer set search_path = public as $$
declare q int; a int; n int;
begin
  if new.marcas is not null then
    new.nuevos := coalesce((new.marcas->>'Agua Inmaculada nuevo')::int, 0);
    new.hielo_chico := coalesce((new.marcas->>'Hielo chico')::int, 0);
    new.hielo_grande := coalesce((new.marcas->>'Hielo grande')::int, 0);
    -- cantidad = solo garrafones (el hielo no es garrafón)
    new.cantidad := coalesce((select sum((value)::int) from jsonb_each_text(new.marcas) where key not in ('Hielo chico','Hielo grande') and value ~ '^\d{1,3}$'), 0);
  end if;
  if coalesce(new.nuevos, 0) > 0 and new.precio_nuevo is null then
    select coalesce(precio_domicilio, precio) into new.precio_nuevo from productos where nombre = 'Garrafón nuevo';
  end if;
  if coalesce(new.hielo_chico, 0) > 0 and new.precio_hielo_chico is null then
    select coalesce(precio_domicilio, precio) into new.precio_hielo_chico from productos where nombre = 'Hielo chico';
  end if;
  if coalesce(new.hielo_grande, 0) > 0 and new.precio_hielo_grande is null then
    select coalesce(precio_domicilio, precio) into new.precio_hielo_grande from productos where nombre = 'Hielo grande';
  end if;
  if new.estado = 'entregado' and coalesce(new.origen, '') <> 'ruta'
     and (coalesce(new.nuevos, 0) > 0 or coalesce(new.hielo_chico, 0) > 0 or coalesce(new.hielo_grande, 0) > 0) then
    q := greatest(coalesce(new.entregado_cantidad, new.cantidad, 0), 0);
    a := least(coalesce(new.alcalina, 0), q);
    n := least(coalesce(new.nuevos, 0), q - a);
    new.monto_cobrado := (q - a - n) * new.precio_unitario + a * coalesce(new.precio_alcalina, new.precio_unitario) + n * coalesce(new.precio_nuevo, new.precio_unitario)
      + coalesce(new.hielo_chico, 0) * coalesce(new.precio_hielo_chico, 28) + coalesce(new.hielo_grande, 0) * coalesce(new.precio_hielo_grande, 38);
  end if;
  return new;
end $$;

create or replace function public.precios_pedido_en_linea()
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'purificada',   (select coalesce(precio_domicilio, precio) from productos where nombre = 'Relleno garrafón' and activo limit 1),
    'alcalina',     (select coalesce(precio_domicilio, precio) from productos where nombre = 'Agua alcalina' and activo limit 1),
    'nuevo',        (select coalesce(precio_domicilio, precio) from productos where nombre = 'Garrafón nuevo' and activo limit 1),
    'hielo_chico',  (select coalesce(precio_domicilio, precio) from productos where nombre = 'Hielo chico' and activo limit 1),
    'hielo_grande', (select coalesce(precio_domicilio, precio) from productos where nombre = 'Hielo grande' and activo limit 1));
$$;

create or replace function public.pedido_en_linea(
  p_telefono text, p_marcas jsonb, p_forma_pago text default 'efectivo',
  p_comentario text default null, p_nombre text default null, p_domicilio text default null
) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_tel text; v_cli clientes%rowtype; v_p productos%rowtype; v_marcas jsonb; v_cant int; v_id bigint; v_nuevo boolean := false; v_alc int := 0; v_pa numeric; v_nue int := 0; v_pn numeric; v_hie int := 0;
  v_com text := nullif(left(trim(coalesce(p_comentario, '')), 500), '');
begin
  -- horario de pedidos en línea: después de la hora de corte ya no se aceptan
  if not ((estado_pedido_en_linea(null))->>'acepta')::boolean then
    return json_build_object('ok', false, 'motivo', 'horario');
  end if;
  v_tel := right(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), 10);
  if length(v_tel) <> 10 then return json_build_object('ok', false, 'motivo', 'telefono'); end if;

  -- límite general anti-bromas
  if (select count(*) from pedidos where origen = 'cliente' and creado_en > now() - interval '1 hour') >= 40 then
    return json_build_object('ok', false, 'motivo', 'saturado');
  end if;
  -- un pedido pendiente por teléfono
  if exists (select 1 from pedidos where estado = 'pendiente' and right(regexp_replace(coalesce(telefono, ''), '\D', '', 'g'), 10) = v_tel) then
    return json_build_object('ok', false, 'motivo', 'pendiente');
  end if;

  -- marcas válidas, de 1 a 20 garrafones en total
  select coalesce(jsonb_object_agg(key, (value)::int), '{}'::jsonb), coalesce(sum((value)::int), 0)
    into v_marcas, v_cant
  from jsonb_each_text(coalesce(p_marcas, '{}'::jsonb))
  where (key in ('Ciel','Epura','Bluerock','Bonafont','Rositas')
         or key in ('Ciel alcalina','Epura alcalina','Bluerock alcalina','Bonafont alcalina','Rositas alcalina')
         or key = 'Agua Inmaculada nuevo' or key in ('Hielo chico','Hielo grande'))
    and value ~ '^\d{1,2}$' and (value)::int > 0;
  v_hie := coalesce((v_marcas->>'Hielo chico')::int, 0) + coalesce((v_marcas->>'Hielo grande')::int, 0);
  v_cant := v_cant - v_hie;
  if (v_cant < 1 and v_hie < 1) or v_cant > 20 or v_hie > 20 then return json_build_object('ok', false, 'motivo', 'cantidad'); end if;
  if v_hie > 0 and exists (select 1 from jsonb_each_text(v_marcas) where key in ('Hielo chico','Hielo grande')
       and (value)::int > 0 and not exists (select 1 from productos where nombre = key and activo and coalesce(precio_domicilio, precio) > 0)) then
    return json_build_object('ok', false, 'motivo', 'hielo');
  end if;

  select * into v_p from productos where nombre = 'Relleno garrafón' and activo;
  if not found then return json_build_object('ok', false, 'motivo', 'cerrado'); end if;
  select coalesce(sum((value)::int), 0) into v_alc from jsonb_each_text(v_marcas) where key like '% alcalina';
  if v_alc > 0 then
    select coalesce(precio_domicilio, precio) into v_pa from productos where nombre = 'Agua alcalina' and activo;
    if v_pa is null then return json_build_object('ok', false, 'motivo', 'alcalina'); end if;
  end if;
  v_nue := coalesce((v_marcas->>'Agua Inmaculada nuevo')::int, 0);
  if v_nue > 0 then
    select coalesce(precio_domicilio, precio) into v_pn from productos where nombre = 'Garrafón nuevo' and activo;
    if v_pn is null then return json_build_object('ok', false, 'motivo', 'nuevo'); end if;
  end if;

  select * into v_cli from clientes
   where tipo = 'domicilio' and activo and right(regexp_replace(coalesce(telefono, ''), '\D', '', 'g'), 10) = v_tel
   order by id limit 1;

  if v_cli.id is null then
    -- cliente nuevo: hace falta su domicilio
    if coalesce(trim(p_domicilio), '') = '' then return json_build_object('ok', false, 'motivo', 'domicilio'); end if;
    v_nuevo := true;
  end if;

  insert into pedidos (nombre, telefono, domicilio, maps_url, producto_id, cantidad, precio_unitario, forma_pago, notas,
                       cliente_id, marcas, origen, revisar, alcalina, precio_alcalina)
  values (coalesce(v_cli.nombre, nullif(left(trim(coalesce(p_nombre, '')), 120), ''), 'Cliente nuevo'),
          v_tel,
          coalesce(v_cli.domicilio, left(trim(p_domicilio), 200)),
          v_cli.maps_url, v_p.id, v_cant, coalesce(v_p.precio_domicilio, v_p.precio),
          case when p_forma_pago = 'transferencia' then 'transferencia' else 'efectivo' end,
          case when v_nuevo then 'CLIENTE NUEVO · ' else '' end || coalesce(v_com, ''),
          v_cli.id, v_marcas, 'cliente', v_nuevo or v_com is not null, v_alc, v_pa)
  returning id into v_id;
  return json_build_object('ok', true, 'id', v_id, 'nuevo', v_nuevo, 'total', (select precio_unitario * (cantidad - least(alcalina, cantidad) - least(nuevos, cantidad - least(alcalina, cantidad))) + least(alcalina, cantidad) * coalesce(precio_alcalina, 0) + least(nuevos, cantidad - least(alcalina, cantidad)) * coalesce(precio_nuevo, 0) + hielo_chico * coalesce(precio_hielo_chico, 0) + hielo_grande * coalesce(precio_hielo_grande, 0) from pedidos where id = v_id));
end $$;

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
           sum(coalesce(pe.hielo_chico, 0)) hch, sum(coalesce(pe.hielo_grande, 0)) hgr,
           count(*) n
    from pedidos pe join perfiles pf on pf.id = pe.asignado_a
    where pe.estado = 'entregado' and pf.rol = 'repartidor' and pe.entregado_en >= v_desde
      and pe.forma_pago_real in ('efectivo','transferencia')
    group by 1
  ), pag as (     -- lo que ya pagó en ventanilla
    select v.forma_pago f, sum(d.importe) m,
           sum(d.cantidad) filter (where p.nombre not in ('Agua alcalina', 'Garrafón nuevo', 'Hielo chico', 'Hielo grande')) pur,
           sum(d.cantidad) filter (where p.nombre = 'Agua alcalina') alc,
           sum(d.cantidad) filter (where p.nombre = 'Garrafón nuevo') nue,
           sum(d.cantidad) filter (where p.nombre = 'Hielo chico') hch,
           sum(d.cantidad) filter (where p.nombre = 'Hielo grande') hgr
    from ventas v join venta_detalle d on d.venta_id = v.id join productos p on p.id = d.producto_id
    where v.cliente_id = v_cli and not v.cancelada and v.fecha >= v_desde
      and v.forma_pago in ('efectivo','transferencia')
    group by 1
    union all
    select pj.forma, sum(pj.monto), sum(pj.pur), sum(pj.alc), sum(pj.nue), 0, 0   -- pagos que recibió un dueño directo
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
       'nue', coalesce((select nue from ent where f='efectivo'), 0) - coalesce((select sum(nue) from pag where f='efectivo'), 0),
       'hch', coalesce((select hch from ent where f='efectivo'), 0) - coalesce((select sum(hch) from pag where f='efectivo'), 0),
       'hgr', coalesce((select hgr from ent where f='efectivo'), 0) - coalesce((select sum(hgr) from pag where f='efectivo'), 0)),
    'transferencia', json_build_object(
       'cobrado', coalesce((select m from ent where f='transferencia'), 0),
       'pagado',  coalesce((select sum(m) from pag where f='transferencia'), 0),
       'pedidos', coalesce((select n from ent where f='transferencia'), 0),
       'pur', coalesce((select pur from ent where f='transferencia'), 0) - coalesce((select sum(pur) from pag where f='transferencia'), 0),
       'alc', coalesce((select alc from ent where f='transferencia'), 0) - coalesce((select sum(alc) from pag where f='transferencia'), 0),
       'nue', coalesce((select nue from ent where f='transferencia'), 0) - coalesce((select sum(nue) from pag where f='transferencia'), 0),
       'hch', coalesce((select hch from ent where f='transferencia'), 0) - coalesce((select sum(hch) from pag where f='transferencia'), 0),
       'hgr', coalesce((select hgr from ent where f='transferencia'), 0) - coalesce((select sum(hgr) from pag where f='transferencia'), 0))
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
  s json; v_debe numeric; v_pur int; v_alc int; v_nue int; v_gn bigint; v_hch int; v_hgr int; v_ph bigint; v_items jsonb := '[]'::jsonb;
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
  v_hch := greatest(coalesce((s->p_forma->>'hch')::int, 0), 0);
  v_hgr := greatest(coalesce((s->p_forma->>'hgr')::int, 0), 0);
  if p_forma = 'efectivo' then v_emp := (s->'empresas'->>'cobrado')::numeric - (s->'empresas'->>'pagado')::numeric; end if;
  if v_debe < 1 and v_emp < 1 then raise exception 'Javier no debe nada en %', p_forma; end if;
  -- efectivo de empresas: entra a la caja de ventanilla (ya es venta de la empresa, no se vuelve a vender)
  if v_emp >= 1 then
    insert into pagos_javier (forma, monto, origen, turno_id, notas)
    values ('efectivo', v_emp, 'empresas', p_turno_id, 'Efectivo de empresas cobrado en caja por ' || coalesce((select nombre from perfiles where id = auth.uid()), 'ventanilla'));
  end if;
  if v_debe < 1 then return json_build_object('ok', true, 'venta_id', null, 'monto', v_emp, 'empresas', v_emp, 'domicilio', 0); end if;
  if v_pur + v_alc + v_nue + v_hch + v_hgr = 0 then v_pur := 1; end if;  -- ajuste de dinero sin garrafones (por correcciones)

  select id into v_rel from productos where nombre = 'Relleno garrafón' limit 1;
  select id into v_ap  from productos where nombre = 'Agua alcalina' limit 1;
  if v_pur > 0 then v_items := v_items || jsonb_build_object('producto_id', v_rel, 'cantidad', v_pur); end if;
  if v_alc > 0 then v_items := v_items || jsonb_build_object('producto_id', v_ap,  'cantidad', v_alc); end if;
  select id into v_gn from productos where nombre = 'Garrafón nuevo' limit 1;
  if v_nue > 0 and v_gn is not null then v_items := v_items || jsonb_build_object('producto_id', v_gn, 'cantidad', v_nue); end if;
  select id into v_ph from productos where nombre = 'Hielo chico' limit 1;
  if v_hch > 0 and v_ph is not null then v_items := v_items || jsonb_build_object('producto_id', v_ph, 'cantidad', v_hch); end if;
  select id into v_ph from productos where nombre = 'Hielo grande' limit 1;
  if v_hgr > 0 and v_ph is not null then v_items := v_items || jsonb_build_object('producto_id', v_ph, 'cantidad', v_hgr); end if;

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
  if v_q < 0 or (v_q < 1 and coalesce(v_p.hielo_chico, 0) + coalesce(v_p.hielo_grande, 0) = 0) then raise exception 'Cantidad no válida'; end if;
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

select nombre, precio, precio_domicilio, activo from productos where nombre in ('Hielo chico','Hielo grande');
-- reenviado 16-dic-2026: el hielo de pedidos en línea no se estaba guardando
