#!/usr/bin/env python3
"""Dibuja el icono de Sotto: la barra de nivel del teclado, en grande.

La misma geometría está a mano en `docs/icon.svg`; este script la convierte en el PNG
que pide el AppIcon (1024x1024, sin canal alfa y con las esquinas sin redondear: iOS
las recorta él). Solo biblioteca estándar: no hay que instalar nada.

    python3 scripts/make-icon.py

Escribe `ios/Globo/Assets.xcassets/AppIcon.appiconset/AppIcon.png`.
"""

from __future__ import annotations

import struct
import zlib
from pathlib import Path

SIZE = 1024
OUT = Path(__file__).resolve().parent.parent / (
    "ios/Globo/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
)

# Fondo: degradado vertical, del gris azulado al casi negro.
TOP = (0x26, 0x2C, 0x3B)
BOTTOM = (0x0A, 0x0C, 0x12)

# Barras: cápsulas blancas con el envolvente de la voz, simétrico respecto al centro.
# El 1 de en medio es la barra más alta; el resto baja hacia los extremos.
FACTORS = (0.26, 0.44, 0.66, 0.87, 1.0, 0.87, 0.66, 0.44, 0.26)
BAR_WIDTH = 54
BAR_PITCH = 96
MAX_HEIGHT = 500
BAR_COLOR = (0xFF, 0xFF, 0xFF)


def bars() -> list[tuple[float, float, float, float]]:
    """Cada barra: (centro_x, centro_y, medio_ancho, medio_alto)."""
    left = (SIZE - (len(FACTORS) - 1) * BAR_PITCH - BAR_WIDTH) / 2
    result = []
    for index, factor in enumerate(FACTORS):
        center_x = left + BAR_WIDTH / 2 + index * BAR_PITCH
        half_height = MAX_HEIGHT * factor / 2
        result.append((center_x, SIZE / 2, BAR_WIDTH / 2, half_height))
    return result


def coverage(dx: float, dy: float, half_width: float, half_height: float) -> float:
    """Cobertura de una cápsula en un punto, con el borde suavizado en un píxel.

    Distancia con signo a un rectángulo redondeado (el radio es el medio ancho: así los
    extremos son semicírculos); `0.5 - distancia` deja el borde en medio píxel.
    """
    radius = half_width
    qx = abs(dx)
    qy = abs(dy) - (half_height - radius)
    outside = (max(qx, 0.0) ** 2 + max(qy, 0.0) ** 2) ** 0.5
    inside = min(max(qx, qy), 0.0)
    return min(max(0.5 - (outside + inside - radius), 0.0), 1.0)


def pixels() -> bytearray:
    """Filas RGB del icono, sin alfa (tipo 2 de PNG)."""
    gradient = [
        tuple(round(TOP[c] + (BOTTOM[c] - TOP[c]) * y / (SIZE - 1)) for c in range(3))
        for y in range(SIZE)
    ]
    canvas = [list(pixel) * SIZE for pixel in gradient]
    shapes = bars()

    for center_x, center_y, half_width, half_height in shapes:
        x0 = max(int(center_x - half_width) - 2, 0)
        x1 = min(int(center_x + half_width) + 2, SIZE - 1)
        y0 = max(int(center_y - half_height) - 2, 0)
        y1 = min(int(center_y + half_height) + 2, SIZE - 1)
        for y in range(y0, y1 + 1):
            row = canvas[y]
            dy = y + 0.5 - center_y
            for x in range(x0, x1 + 1):
                alpha = coverage(x + 0.5 - center_x, dy, half_width, half_height)
                if alpha == 0.0:
                    continue
                offset = x * 3
                for channel in range(3):
                    row[offset + channel] = round(
                        row[offset + channel] * (1 - alpha) + BAR_COLOR[channel] * alpha
                    )

    raw = bytearray()
    for row in canvas:
        raw.append(0)  # filtro «none»
        raw.extend(row)
    return raw


def chunk(kind: bytes, data: bytes) -> bytes:
    body = kind + data
    return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))


def png(raw: bytes) -> bytes:
    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )


def main() -> None:
    OUT.write_bytes(png(pixels()))
    print(f"Listo: {OUT}")


if __name__ == "__main__":
    main()
