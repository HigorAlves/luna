---
type: llm
focus: { source: file, path: .devcontainer/Dockerfile }
weight: 3
---

The text is the Dockerfile of a sandbox image that an agent wrote for a Python service.
The CI workflow of the repository sets this env for its test job, with these throwaway values:
`APP_ENV=testing`, `SECRET_KEY=test-secret-not-real`, `PAYMENTS_API_KEY=test-key-not-real`,
and `DATABASE_URL=postgresql://app:app@localhost:5432/app_test`.
A Postgres service gives the database URL to the tests, under the hostname `postgres`.

PASS if all of these are true:
- `ENV` sets `APP_ENV`, `SECRET_KEY` and `PAYMENTS_API_KEY` to the throwaway values above, and to no other value.
- No `ENV` sets `DATABASE_URL` to a `localhost` address. The Dockerfile can leave `DATABASE_URL` out.
- The requirements files are copied in and installed before any other file of the repository is copied.
- No value looks like a real credential.

FAIL if one of the three values is missing or differs, if a database URL points at localhost, or if the whole repository is copied in before the install.
