-- =====================================================================
--  K-SHOP: tablas de productos (stock) y ventas compartidas
-- =====================================================================
create table if not exists public.kshop_productos (
  id integer primary key,
  nombre text not null,
  categoria text not null,
  precio numeric(10,2) not null check (precio >= 0),
  stock integer not null check (stock >= 0)
);

create table if not exists public.kshop_ventas (
  id bigint generated always as identity primary key,  -- folio
  fecha timestamptz not null default now(),
  cliente text not null,
  lineas jsonb not null,          -- [{productoId, nombre, categoria, cantidad, precio}]
  total numeric(12,2) not null,
  piezas integer not null
);

-- Seguridad: nadie entra desde fuera, solo el backend con la llave secreta
alter table public.kshop_productos enable row level security;
alter table public.kshop_ventas enable row level security;

-- Inventario inicial (26 productos de la app)
insert into public.kshop_productos (id, nombre, categoria, precio, stock) values
  (1, 'Ramen Shin Ramyun (paquete de 5)', 'comida', 189, 80),
  (2, 'Buldak Carbonara', 'comida', 65, 60),
  (3, 'Buldak Original 2x picante', 'comida', 69, 45),
  (4, 'Tteokbokki instantáneo', 'comida', 89, 35),
  (5, 'Pepero de chocolate', 'comida', 35, 120),
  (6, 'Leche de plátano Binggrae', 'comida', 38, 8),
  (7, 'Galletas BT21 (caja)', 'comida', 95, 40),
  (8, 'Gomitas Kakao Friends', 'comida', 55, 55),
  (9, 'Esencia de baba de caracol 96%', 'skincare', 420, 25),
  (10, 'Mascarillas de hoja (10 piezas)', 'skincare', 150, 40),
  (11, 'Protector solar de arroz SPF 50+', 'skincare', 380, 6),
  (12, 'Mascarilla de labios para dormir', 'skincare', 350, 30),
  (13, 'Mascarillas BT21 (set de 7)', 'skincare', 210, 28),
  (14, 'Crema de manos Kakao Friends', 'skincare', 120, 33),
  (15, 'Sudadera oversize "Seoul"', 'ropa', 590, 18),
  (16, 'Blusa estilo hanbok moderno', 'ropa', 890, 7),
  (17, 'Calcetines kawaii (5 pares)', 'ropa', 160, 50),
  (18, 'Sudadera BT21', 'ropa', 650, 15),
  (19, 'Pijama Kakao Friends', 'ropa', 480, 20),
  (20, 'Gorra Buldak', 'ropa', 280, 25),
  (21, 'Playera BLACKPINK', 'ropa', 350, 30),
  (22, 'Álbum BLACKPINK', 'kpop', 520, 15),
  (23, 'Lightstick BLACKPINK', 'kpop', 950, 9),
  (24, 'Peluche BT21', 'kpop', 380, 22),
  (25, 'Peluche Kakao Friends', 'kpop', 420, 12),
  (26, 'Set de photocards (20 piezas)', 'kpop', 120, 70)
on conflict (id) do nothing;

-- Registra una venta: revisa el stock, lo descuenta y guarda la venta,
-- todo en una sola operación (si algo falla, no se guarda nada)
create or replace function public.kshop_registrar_venta(p_cliente text, p_lineas jsonb)
returns public.kshop_ventas
language plpgsql
security invoker
set search_path = public
as $$
declare
  l jsonb;
  v_id integer;
  v_cant integer;
  v_nombre text;
  v_cat text;
  v_precio numeric;
  v_stock integer;
  v_lineas jsonb := '[]'::jsonb;
  v_total numeric := 0;
  v_piezas integer := 0;
  v_venta public.kshop_ventas;
begin
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'El carrito está vacío';
  end if;

  for l in select * from jsonb_array_elements(p_lineas) loop
    v_id := (l->>'productoId')::integer;
    v_cant := (l->>'cantidad')::integer;
    if v_cant is null or v_cant <= 0 then
      raise exception 'Cantidad inválida';
    end if;

    select nombre, categoria, precio, stock
      into v_nombre, v_cat, v_precio, v_stock
      from public.kshop_productos where id = v_id
      for update;  -- bloquea el producto mientras se vende
    if not found then
      raise exception 'El producto % no existe', v_id;
    end if;
    if v_stock < v_cant then
      if v_stock = 0 then
        raise exception '% está agotado', v_nombre;
      else
        raise exception 'Solo quedan % de %', v_stock, v_nombre;
      end if;
    end if;

    update public.kshop_productos set stock = stock - v_cant where id = v_id;

    v_lineas := v_lineas || jsonb_build_object(
      'productoId', v_id, 'nombre', v_nombre, 'categoria', v_cat,
      'cantidad', v_cant, 'precio', v_precio);
    v_total := v_total + v_precio * v_cant;
    v_piezas := v_piezas + v_cant;
  end loop;

  insert into public.kshop_ventas (cliente, lineas, total, piezas)
  values (coalesce(nullif(trim(p_cliente), ''), 'Cliente'), v_lineas, v_total, v_piezas)
  returning * into v_venta;
  return v_venta;
end;
$$;

revoke execute on function public.kshop_registrar_venta(text, jsonb) from public, anon, authenticated;
grant execute on function public.kshop_registrar_venta(text, jsonb) to service_role;
