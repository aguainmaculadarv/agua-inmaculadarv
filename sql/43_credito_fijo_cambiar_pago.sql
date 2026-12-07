-- =====================================================================
-- AGUA INMACULADA · CLIENTE SIEMPRE A CRÉDITO + CAMBIAR FORMA DE PAGO (07-dic-2026)
--  1) clientes.siempre_credito: sus ventas (planta o entrega) se guardan a crédito
--     aunque en ventanilla elijan otra forma. Espinosa queda marcado.
--  2) cambiar_pago_venta (solo dueños): cambia la forma de pago de una nota, deja
--     anotado quién/por qué y, si el turno ya cerró, recalcula su corte.
-- Se puede correr más de una vez sin problema.
-- =====================================================================
alter table public.clientes add column if not exists siempre_credito boolean not null default false;
alter table public.ventas add column if not exists notas text;

create or replace function public.venta_credito_fijo()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.cliente_id is not null and new.forma_pago <> 'credito'
     and coalesce(new.canal, '') <> 'repartidor'
     and exists (select 1 from clientes where id = new.cliente_id and siempre_credito) then
    new.forma_pago := 'credito';
  end if;
  return new;
end $$;
drop trigger if exists ventas_credito_fijo on public.ventas;
create trigger ventas_credito_fijo before insert on public.ventas
  for each row execute function public.venta_credito_fijo();

create or replace function public.cambiar_pago_venta(p_venta_id bigint, p_forma text, p_motivo text)
returns json language plpgsql security definer set search_path = public as $$
declare v ventas%rowtype; t turnos%rowtype; d_ef numeric := 0; d_tr numeric := 0;
begin
  if not es_dueno() then raise exception 'Solo los dueños pueden cambiar la forma de pago'; end if;
  if p_forma not in ('efectivo','transferencia','credito') then raise exception 'Forma de pago no válida'; end if;
  if nullif(trim(coalesce(p_motivo, '')), '') is null then raise exception 'Escribe el motivo'; end if;
  select * into v from ventas where id = p_venta_id for update;
  if not found then raise exception 'Nota no encontrada'; end if;
  if v.cancelada then raise exception 'La nota está cancelada'; end if;
  if v.forma_pago = p_forma then return json_build_object('ok', true, 'sin_cambio', true); end if;

  update ventas set forma_pago = p_forma,
    notas = concat_ws(' · ', nullif(notas, ''), format('Pago cambiado %s → %s por %s el %s: %s', v.forma_pago, p_forma,
      coalesce((select nombre from perfiles where id = auth.uid()), 'dueño'), to_char(now() at time zone 'America/Mexico_City', 'DD/MM HH24:MI'), p_motivo))
  where id = v.id;

  -- si el turno de planta ya cerró, ajustar su corte
  select * into t from turnos where id = v.turno_id;
  if found and t.estado = 'cerrado' and t.tipo = 'planta' then
    d_ef := case when p_forma = 'efectivo' then v.total else 0 end - case when v.forma_pago = 'efectivo' then v.total else 0 end;
    d_tr := case when p_forma = 'transferencia' then v.total else 0 end - case when v.forma_pago = 'transferencia' then v.total else 0 end;
    update turnos set ventas_efectivo = coalesce(ventas_efectivo, 0) + d_ef,
      ventas_transferencia = coalesce(ventas_transferencia, 0) + d_tr,
      efectivo_esperado = coalesce(efectivo_esperado, 0) + d_ef,
      diferencia_caja = case when efectivo_contado is null then diferencia_caja else efectivo_contado - (coalesce(efectivo_esperado, 0) + d_ef) end,
      notas_cierre = case when d_ef <> 0 or d_tr <> 0 then concat_ws(' · ', nullif(notas_cierre, ''), format('Corte ajustado: nota #%s pasó de %s a %s', v.id, v.forma_pago, p_forma)) else notas_cierre end
    where id = t.id;
  end if;
  return json_build_object('ok', true);
end $$;
grant execute on function public.cambiar_pago_venta to authenticated;

-- Espinosa siempre a crédito
update public.clientes set siempre_credito = true where activo and (nombre ilike '%espinos%' or nombre ilike '%espinoz%');

select nombre, siempre_credito from clientes where siempre_credito;
