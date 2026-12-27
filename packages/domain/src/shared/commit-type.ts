// The conventional-commit type a card's kind stands for, in a PR's title and in a split's branch.
const KIND_TYPE: Record<string, string> = { bug: "fix", fix: "fix", feature: "feat", feat: "feat", chore: "chore", task: "chore", refactor: "refactor", docs: "docs" };

export const commitTypeOf = (kind: string | null | undefined): string => KIND_TYPE[(kind ?? "").toLowerCase()] ?? "feat";
