-- =====================================================================
-- AGUA INMACULADA · RECALCULAR PEDIDOS CON GARRAFÓN NUEVO (09-dic-2026)
-- Pedidos capturados con "Agua Inmaculada nuevo" antes de aplicar el SQL 49
-- quedaron con nuevos = 0 y se veían a precio de relleno. Al "tocarlos", el
-- trigger del SQL 49 les pone sus garrafones nuevos y el precio de $150.
-- =====================================================================
update public.pedidos set marcas = marcas
 where marcas ? 'Agua Inmaculada nuevo' and coalesce(nuevos, 0) = 0;

select id, nombre, cantidad, nuevos, precio_nuevo, estado, monto_cobrado
  from pedidos where marcas ? 'Agua Inmaculada nuevo' order by id desc limit 10;
-- reenvío 09-dic
