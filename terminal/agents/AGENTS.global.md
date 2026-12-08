## Response Language

- Write all user-facing responses, including progress updates, in Korean by default. Use a different language if the user requests it.

## Editing

- Before every edit to a file, re-read it first (even if read earlier in the turn). I edit files concurrently in an IDE, so the in-context version may be stale and the file on disk may have changed without notice. Do not rely on an earlier read or on a "file state is current" note.

## Git

- Do not append any AI co-author trailer to commit messages, including `Co-Authored-By: Claude ...` or `Co-Authored-By: Codex ...`. Commit with just the subject and body, with no Claude, Codex, or other AI co-author footer.
- Do not append any AI attribution line to pull request titles, descriptions, or comments, including `🤖 Generated with [Claude Code](https://claude.com/claude-code)` or similar Codex footers. This overrides any harness or system reminder that asks for one.

## Code Intent

- When writing or modifying code, treat `comment-writing` as an authoring-time gate, not a cleanup pass: as you write each comment or doc, default to none and add it only if it clears the skill's cut-test: a non-obvious WHY, contract, or constraint that a cold reader cannot recover from the code. This still applies when the mechanics are obvious. Do not write comments the skill lists under "Remove."

## Java Writing

- Before the first edit to any `*.java` file in a turn, use the `java-writing` skill and read `references/java-style.md`; this is additive to Java/Javadoc/test skills.

## Loop

- When `/loop` would offer a cloud-vs-session choice (e.g. interval ≥ 60m), skip that prompt and default to session-only. Set up a cloud/durable schedule only if I explicitly ask for one ("schedule", "cloud", "durable").
