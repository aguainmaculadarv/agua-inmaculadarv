-- =====================================================================
-- AGUA INMACULADA · PEDIDOS A DOMICILIO TAMBIÉN EN TURNO DE CAMIONETA (08-dic-2026)
-- Javier puede entregar pedidos de Real del Valle sin cerrar su turno de empresas.
-- En el cierre de camioneta, esos garrafones cuentan como entregados (no faltan).
-- El dinero de domicilio se sigue pagando en caja ("Pagar en caja").
-- =====================================================================
create or replace function public.entregar_pedido(p_pedido_id bigint, p_turno_id bigint, p_cantidad int, p_forma_pago text)
returns numeric
language plpgsql security definer set search_path = public as $$
declare v_t turnos%rowtype; v_p pedidos%rowtype; v_monto numeric;
begin
  select * into v_t from turnos where id = p_turno_id;
  if not found or v_t.estado <> 'abierto' or v_t.tipo not in ('moto','camioneta') then raise exception 'Abre tu turno de reparto primero'; end if;
  if v_t.usuario_id <> auth.uid() then raise exception 'El turno no es tuyo'; end if;
  select * into v_p from pedidos where id = p_pedido_id for update;
  if not found or v_p.estado <> 'pendiente' then raise exception 'El pedido ya no está pendiente'; end if;
  if p_forma_pago not in ('efectivo','transferencia') then raise exception 'Forma de pago no válida'; end if;
  -- si hay alcalina, esos garrafones van a su precio; si Javier entrega menos, se descuenta primero de purificada
  v_monto := (coalesce(p_cantidad, v_p.cantidad) - least(coalesce(v_p.alcalina, 0), coalesce(p_cantidad, v_p.cantidad))) * v_p.precio_unitario
           + least(coalesce(v_p.alcalina, 0), coalesce(p_cantidad, v_p.cantidad)) * coalesce(v_p.precio_alcalina, v_p.precio_unitario);
  update pedidos set estado = 'entregado', entregado_en = now(), entregado_cantidad = coalesce(p_cantidad, v_p.cantidad),
    forma_pago_real = p_forma_pago, monto_cobrado = v_monto, turno_id = p_turno_id, asignado_a = auth.uid()
  where id = p_pedido_id;
  return v_monto;
end $$;

do $$
declare d text;
begin
  d := pg_get_functiondef('public.cerrar_turno_reparto(bigint,int,int,numeric,text)'::regprocedure);
  if position('and origen = ''ruta''' in d) > 0 then
    d := replace(d, 'and estado = ''entregado'' and origen = ''ruta''', 'and estado = ''entregado''');
    execute d;
    raise notice 'Cierre de camioneta ajustado: cuenta todos los pedidos entregados del turno';
  end if;
end $$;

select 'Pedidos en camioneta listo' as resultado;
