export const QA_DIR: string;
export function scenarioOf(file: string): { n: number; slug: string } | null;
export function chaptersOf(rows: readonly { title: string; seconds: number }[]): { title: string; start: number }[];
export interface ReporterTest { title: string; location: { file: string; line: number; column: number } }
export interface ReporterResult { status: string; duration: number; attachments: readonly { name: string; path?: string; contentType: string }[]; error?: { message?: string } }
export type Run = (cmd: string, args: string[], options?: { encoding: "utf8" }) => { status: number | null; stdout: string | Buffer };
export default class QaReporter {
  constructor(options?: { dir?: string; run?: Run });
  printsToStdio(): boolean;
  onTestEnd(test: ReporterTest, result: ReporterResult): void;
  onEnd(): void;
  onExit(): void;
}
