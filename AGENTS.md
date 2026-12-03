# Working on SoXin

Write project documentation in English. Read the [design](docs/design.md) and the owner's answers in [open questions](docs/questions.md) before changing a component. Record unresolved questions with space for an inline answer. Carry answered decisions into the design when implementing them.

- Follow the [mobile implementation plan](docs/implementation-plan.md) for build order and acceptance checks.
- Keep the Flutter screens, local SQLite repositories, turn coordinator, and HTTPS model adapters independently replaceable.
- Pass the original input and selected local memories to the chat adapter. Keep the chat and memory model IDs independently configurable.
- Preserve read-before-write ordering. Apply approved proposals and their replay marker in one transaction. Archive a previous current profile value in the same transaction that installs the replacement.
- Make health and profile records editable through the mobile UI. Keep the Finance data view read-only and use confirmed model proposals for in-app finance changes. Apply shared validation to manual edits, imports, and model proposals.
- Use synthetic records in examples and tests. Keep credentials, private databases, cached photos, and exported backups outside Git.
- Keep the README accurate about verified startup, build, and test commands.
- Treat [legacy](legacy/README.md) as the archived desktop, Discord, and Termux implementation and the source of the migration tool.
