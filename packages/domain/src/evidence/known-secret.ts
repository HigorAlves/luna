// The film of an app that the machine started (RFC 0020) can show a secret that the machine gave that app: a value with no known shape, under a
// harmless label, passes every pattern. The machine knows the values, so it looks for them. Pure.
import { secretRedactor } from "@domain/shared/redact-secrets.ts";

/** A shorter value (`true`, a port, a PIN) is on a page by chance. */
const MIN_LENGTH = 8;

/** Text recognition breaks a long value over lines and mistakes the case of a letter. */
const flat = (text: string): string => text.replace(/\s+/g, "").toLowerCase();

/** Whether `text` holds one of the values, as it is or in a form the redactor knows. */
export function showsKnownSecret(text: string, values: Readonly<Record<string, string>>): boolean {
  const long = Object.fromEntries(Object.entries(values).filter(([, value]) => value.length >= MIN_LENGTH));
  if (secretRedactor(long)(text) !== text) return true;
  const seen = flat(text);
  return Object.values(long).some((value) => flat(value).length >= MIN_LENGTH && seen.includes(flat(value)));
}
