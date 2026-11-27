# =====================================================================
#  API DE K-SHOP  ·  Python + FastAPI + Supabase  ·  Publicada en Vercel
#
#  Guarda las ventas de TODOS los celulares en un solo lugar (Supabase),
#  para que el panel del administrador vea todas las compras.
#
#  Ventanillas (endpoints):
#    GET  /                 -> revisar que la API está viva
#    GET  /productos        -> productos con su stock actual
#    GET  /ventas?desde=N   -> ventas con folio mayor a N (para ir por las nuevas)
#    POST /ventas           -> registrar una compra (revisa y descuenta el stock)
# =====================================================================
import os

import httpx
from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

# --- Llaves (se ponen en Vercel -> Settings -> Environment Variables) ---
SUPABASE_URL = os.environ.get("SUPABASE_URL", "").rstrip("/")
SUPABASE_KEY = os.environ.get("SUPABASE_KEY", "")

app = FastAPI(title="API K-Shop")

# Permite que la app (celular, web) hable con la API
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


# --- Ayudantes -------------------------------------------------------
def respuesta(codigo: int, mensaje: str):
    """Contesta siempre con {"mensaje": "..."} para que la app lo entienda."""
    return JSONResponse(status_code=codigo, content={"mensaje": mensaje})


def supabase(metodo: str, ruta: str, params: dict | None = None, json=None):
    """Habla con Supabase (su API REST). ruta: 'kshop_ventas', 'rpc/...'."""
    return httpx.request(
        metodo,
        f"{SUPABASE_URL}/rest/v1/{ruta}",
        params=params,
        json=json,
        headers={
            "apikey": SUPABASE_KEY,
            "Content-Type": "application/json",
            "Prefer": "return=representation",
        },
        timeout=20,
    )


def formato_venta(v: dict) -> dict:
    """Convierte una fila de kshop_ventas al formato que usa la app."""
    return {
        "folio": v["id"],
        "fecha": v["fecha"],
        "cliente": v["cliente"],
        "lineas": v["lineas"],
        "total": float(v["total"]),
        "piezas": v["piezas"],
    }


# --- Ventanillas -----------------------------------------------------
@app.get("/")
def inicio():
    if not (SUPABASE_URL and SUPABASE_KEY):
        return respuesta(500, "Faltan variables: SUPABASE_URL o SUPABASE_KEY")
    return {"mensaje": "API de K-Shop funcionando"}


@app.get("/productos")
def productos():
    """Productos con su stock actual (el stock baja con cada venta)."""
    try:
        r = supabase("GET", "kshop_productos",
                     params={"select": "id,nombre,categoria,precio,stock", "order": "id.asc"})
        r.raise_for_status()
        return [{**p, "precio": float(p["precio"])} for p in r.json()]
    except Exception:
        return respuesta(500, "Error al obtener los productos")


@app.get("/ventas")
def ventas(desde: int = 0):
    """Ventas con folio mayor a 'desde'. La app pide solo las nuevas cada 5 segundos."""
    try:
        r = supabase("GET", "kshop_ventas", params={
            "select": "*",
            "id": f"gt.{desde}",
            "order": "id.asc",
            "limit": "1000",
        })
        r.raise_for_status()
        return [formato_venta(v) for v in r.json()]
    except Exception:
        return respuesta(500, "Error al obtener las ventas")


@app.post("/ventas")
async def registrar_venta(request: Request):
    """Registra una compra: {"cliente": "...", "lineas": [{"productoId": 1, "cantidad": 2}]}.
    Supabase revisa el stock, lo descuenta y guarda la venta en un solo paso."""
    try:
        cuerpo = await request.json()
    except Exception:
        cuerpo = {}
    cliente = str(cuerpo.get("cliente") or "Cliente").strip()[:60]
    lineas = cuerpo.get("lineas")
    if not isinstance(lineas, list) or not lineas:
        return respuesta(400, "El carrito está vacío")
    limpias = []
    for l in lineas:
        try:
            pid = int(l["productoId"])
            cantidad = int(l["cantidad"])
        except (KeyError, TypeError, ValueError):
            return respuesta(400, "Datos de la compra inválidos")
        if cantidad <= 0:
            return respuesta(400, "Cantidad inválida")
        limpias.append({"productoId": pid, "cantidad": cantidad})

    try:
        r = supabase("POST", "rpc/kshop_registrar_venta",
                     json={"p_cliente": cliente, "p_lineas": limpias})
    except Exception:
        return respuesta(500, "No se pudo conectar con la base de datos")
    if r.status_code >= 400:
        # Errores de la función (sin stock, producto inexistente...) traen su mensaje
        try:
            mensaje = r.json().get("message") or "No se pudo registrar la venta"
        except Exception:
            mensaje = "No se pudo registrar la venta"
        return respuesta(400, mensaje)
    venta = r.json()
    if isinstance(venta, list):
        venta = venta[0]
    return JSONResponse(status_code=201, content=formato_venta(venta))
