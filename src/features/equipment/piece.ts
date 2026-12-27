/**
 * Espejo de `gear_match_key` en la base: la identidad de una pieza sin contar
 * mayúsculas ni espacios de más.
 */
export function gearKey(maker: string | null, model: string | null, mount: string | null = null) {
  const clean = (value: string | null) => (value || "").replace(/\s+/g, " ").trim().toLowerCase();
  return [clean(maker), clean(model), ...(mount === null ? [] : [clean(mount)])].join("|");
}

/**
 * De las piezas con ese nombre, la que corresponde. Una persona puede tener
 * dos iguales: si [current] (la que el rollo ya tiene) es una de ellas, se
 * queda; si no, la primera que dio de alta.
 */
export function pickPiece(rows: { id: number }[], current: number | null = null) {
  if (current !== null && rows.some((row) => row.id === current)) return current;
  return rows.length ? Math.min(...rows.map((row) => row.id)) : null;
}
