-- =====================================================================
-- AGUA INMACULADA · PEDIDO #396 = 1 HIELO GRANDE (14-dic-2026)
-- Se capturó antes de que existiera el hielo a domicilio y quedó como
-- 1 garrafón a $38. Queda como 0 garrafones + 1 hielo grande $38.
-- Requiere el SQL 55 (columnas de hielo). Se puede correr más de una vez.
-- =====================================================================
update public.pedidos
   set marcas = '{"Hielo grande": 1}'::jsonb, cantidad = 0, entregado_cantidad = 0,
       hielo_grande = 1, precio_hielo_grande = 38, precio_unitario = 28, monto_cobrado = 38
 where id = 396 and estado = 'entregado' and (marcas ? 'Hielo grande');

select id, cantidad, entregado_cantidad, hielo_grande, monto_cobrado from public.pedidos where id = 396;
