-- =====================================================================
-- AGUA INMACULADA · UNIR "ESPINOZA" (planta) CON "CONSTRUCCIONES ESPINOSA" (07-dic-2026)
-- Pasa TODO el historial del registro de planta al de empresa (ventas, entregas,
-- precios, cobros, etc.), completa datos que le falten al bueno y desactiva el otro.
-- Solo actúa si encuentra exactamente uno de cada uno; si no, no cambia nada.
-- =====================================================================
do $$
declare v_new bigint; v_old bigint; n_new int; n_old int; r record; v_n int; v_tot int := 0; o clientes%rowtype;
begin
  select count(*), min(id) into n_new, v_new from clientes where nombre ilike '%construcciones espino%';
  if n_new <> 1 then raise exception 'Encontré % clientes "Construcciones Espinosa"; no se cambió nada', n_new; end if;
  select count(*), min(id) into n_old, v_old from clientes
   where (nombre ilike '%espinos%' or nombre ilike '%espinoz%') and id <> v_new and nombre not ilike '%unido a%';
  if n_old = 0 then raise notice 'Solo existe Construcciones Espinosa: nada que unir.'; return; end if;
  if n_old > 1 then raise exception 'Encontré % otros clientes Espinosa/Espinoza; no se cambió nada', n_old; end if;
  select * into o from clientes where id = v_old;

  -- completar datos que le falten al bueno
  update clientes c set
    telefono = coalesce(c.telefono, o.telefono), rfc = coalesce(c.rfc, o.rfc), razon_social = coalesce(c.razon_social, o.razon_social),
    regimen_fiscal = coalesce(c.regimen_fiscal, o.regimen_fiscal), cp_fiscal = coalesce(c.cp_fiscal, o.cp_fiscal),
    uso_cfdi = coalesce(c.uso_cfdi, o.uso_cfdi), correo_factura = coalesce(c.correo_factura, o.correo_factura),
    constancia_path = coalesce(c.constancia_path, o.constancia_path), precio_especial = coalesce(c.precio_especial, o.precio_especial),
    siempre_credito = c.siempre_credito or o.siempre_credito, activo = true
  where c.id = v_new;

  -- precios especiales repetidos: se queda el del bueno
  delete from cliente_precios x using cliente_precios y
   where x.cliente_id = v_old and y.cliente_id = v_new and y.producto_id = x.producto_id;

  for r in
    select tc.table_schema s, tc.table_name t, kcu.column_name c
    from information_schema.table_constraints tc
    join information_schema.key_column_usage kcu on kcu.constraint_name = tc.constraint_name and kcu.table_schema = tc.table_schema
    join information_schema.constraint_column_usage ccu on ccu.constraint_name = tc.constraint_name and ccu.table_schema = tc.table_schema
    where tc.constraint_type = 'FOREIGN KEY' and ccu.table_name = 'clientes' and ccu.column_name = 'id' and tc.table_schema = 'public'
  loop
    execute format('update %I.%I set %I = $1 where %I = $2', r.s, r.t, r.c, r.c) using v_new, v_old;
    get diagnostics v_n = row_count;
    if v_n > 0 then raise notice '%: % registros movidos', r.t, v_n; end if;
    v_tot := v_tot + v_n;
  end loop;

  update clientes set activo = false, nombre = nombre || ' (unido a Construcciones Espinosa)' where id = v_old;
  raise notice 'Listo: % registros pasaron de "%" (id %) a Construcciones Espinosa (id %)', v_tot, o.nombre, v_old, v_new;
end $$;

select id, nombre, activo, siempre_credito, precio_especial from clientes where nombre ilike '%espino%';
