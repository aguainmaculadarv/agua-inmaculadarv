-- =====================================================================
-- AGUA INMACULADA · PAGO DE JAVIER: CONTAR SOLO DESDE HOY 10-DIC (10-dic-2026)
-- Por decisión de Arqui, "Pagar en caja" toma solo lo de hoy en adelante
-- (se quita la diferencia de $244 del pedido #334 del 09-dic).
-- No se borra nada: entregas y ventas quedan igual.
-- =====================================================================
insert into public.config (clave, texto, descripcion)
values ('javier_saldo_desde', '2026-12-10', 'Desde qué día se cuenta lo que Javier debe pagar en planta')
on conflict (clave) do update set texto = '2026-12-10';

select clave, texto from config where clave in ('javier_saldo_desde','javier_empresas_desde');
