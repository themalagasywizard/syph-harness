// A small JSON Schema checker for the contract tests: type, properties, required, items, enum and $ref.
// It covers exactly what contracts/api/schemas.json uses, so no validator library is needed.
type Schema = { type?: string | string[]; properties?: Record<string, Schema>; required?: string[]; items?: Schema; enum?: unknown[]; $ref?: string };

export function validate(value: unknown, schema: Schema, defs: Record<string, Schema>, path = "$"): string[] {
  if (schema.$ref) {
    const name = schema.$ref.replace("#/$defs/", "");
    const target = defs[name];
    if (!target) return [`${path}: unknown schema ${name}`];
    return validate(value, target, defs, path);
  }
  if (schema.enum && !schema.enum.includes(value)) return [`${path}: ${JSON.stringify(value)} is not one of ${JSON.stringify(schema.enum)}`];
  const types = schema.type === undefined ? [] : Array.isArray(schema.type) ? schema.type : [schema.type];
  if (types.length && !types.some((t) => is(value, t))) return [`${path}: expected ${types.join(" or ")}, got ${kind(value)}`];
  const errors: string[] = [];
  if (is(value, "object")) {
    const o = value as Record<string, unknown>;
    for (const k of schema.required ?? []) if (!(k in o) || o[k] === undefined) errors.push(`${path}.${k}: missing`);
    for (const [k, sub] of Object.entries(schema.properties ?? {})) {
      // An optional field may be absent or null (the Swift and TypeScript models treat both as missing).
      if (o[k] === undefined || (o[k] === null && !(schema.required ?? []).includes(k))) continue;
      errors.push(...validate(o[k], sub, defs, `${path}.${k}`));
    }
  }
  if (Array.isArray(value) && schema.items) value.forEach((v, i) => errors.push(...validate(v, schema.items!, defs, `${path}[${i}]`)));
  return errors;
}

function is(v: unknown, t: string) {
  switch (t) {
    case "string": return typeof v === "string";
    case "number": return typeof v === "number" && Number.isFinite(v);
    case "integer": return typeof v === "number" && Number.isInteger(v);
    case "boolean": return typeof v === "boolean";
    case "array": return Array.isArray(v);
    case "object": return typeof v === "object" && v !== null && !Array.isArray(v);
    case "null": return v === null;
    default: return false;
  }
}

const kind = (v: unknown) => (v === null ? "null" : Array.isArray(v) ? "array" : typeof v);
