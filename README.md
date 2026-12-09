# mastermind-status

Public, non-sensitive status snapshot for the MASTERMIND ACADEMY project status page.

`ops.json` is rewritten hourly by `.github/workflows/publish.yml`. It contains only:

- HTTP status codes and response times for the public surfaces (app, admin panel, website AR/FR, booking pages, store pages, the app database REST endpoint);
- the state of the private ops repo (`mastermind-ops`): last monitor / backup / keep-alive run conclusions, the last backup whose restore test passed, the last live-app export commit.

No client data, no counts, no keys. The status page reads `ops.json` over HTTPS and adds the coach-only numbers itself, after sign-in.

The workflow needs one secret, `OPS_TOKEN`: a fine-grained token with read-only access to `mastermind-ops` (Actions + Contents). If the secret is missing or expires, `ops.json` stops updating and the status page says so instead of showing a stale green light.
