-- =====================================================================
-- AGUA INMACULADA · PAGO DE JAVIER: CONTAR DESDE HOY 11-DIC (11-dic-2026)
-- Ayer se cruzó efectivo/transferencia al pagar (el total cuadró). Por decisión
-- de Arqui, "Pagar en caja" empieza hoy. No se borra nada.
-- =====================================================================
update public.config set texto = '2026-12-11' where clave in ('javier_saldo_desde', 'javier_empresas_desde');
select clave, texto from config where clave in ('javier_saldo_desde','javier_empresas_desde');
