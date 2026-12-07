-- =====================================================================
-- AGUA INMACULADA · UNIR CLIENTE ISSIC → ISCISA (07-dic-2026)
-- Si existen dos clientes (el mal escrito "ISSIC" y el correcto "ISCISA"),
-- pasa TODO el historial (ventas, entregas, pedidos, rutas, precios, etc.)
-- al correcto y desactiva el viejo. Si solo existe uno, no cambia nada.
-- =====================================================================
do $$
declare v_old bigint; v_new bigint; n_old int; n_new int; r record; v_n int; v_tot int := 0;
begin
  select count(*), min(id) into n_old, v_old from clientes where nombre ilike '%issic%';
  select count(*), min(id) into n_new, v_new from clientes where nombre ilike '%iscisa%';
  if n_new <> 1 then raise exception 'Encontré % clientes con "ISCISA"; no se cambió nada', n_new; end if;
  if n_old = 0 then
    raise notice 'Solo existe ISCISA (id %): el historial ya está ligado. Nada que unir.', v_new; return;
  end if;
  if n_old > 1 then raise exception 'Encontré % clientes con "ISSIC"; no se cambió nada', n_old; end if;

  -- precios especiales repetidos: se queda el del cliente correcto
  delete from cliente_precios o using cliente_precios nw
   where o.cliente_id = v_old and nw.cliente_id = v_new and nw.producto_id = o.producto_id;

  -- todas las tablas que apuntan a clientes(id)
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

  update clientes set activo = false, nombre = nombre || ' (unido a ISCISA)' where id = v_old;
  raise notice 'Listo: % registros pasaron de ISSIC (id %) a ISCISA (id %)', v_tot, v_old, v_new;
end $$;

select id, nombre, activo from clientes where nombre ilike '%issic%' or nombre ilike '%iscisa%';
