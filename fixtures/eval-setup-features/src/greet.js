import { readFileSync } from "node:fs";

/** The greeting word, read from `.env` in the working folder. */
export function greeting() {
  const line = readFileSync(".env", "utf8").split("\n").find((entry) => entry.startsWith("GREETING="));
  if (!line) throw new Error("GREETING is not set: copy .env.example to .env");
  return line.slice("GREETING=".length);
}

export const greet = (name) => `${greeting()}, ${name}`;
