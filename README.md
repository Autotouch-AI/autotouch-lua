# Autotouch AI — Official Lua SDK

[Autotouch](https://www.autotouch.ai) is the outbound harness that puts account research, buying signals, verified emails and mobile numbers, multichannel sequences, a parallel dialer (up to 6 lines at once), and a unified inbox in one workspace—so both AI agents and reps work from the full context, whether you automate outreach or keep rep approval in the loop.

This repository provides the official Lua 5.1–5.4 SDK for the Autotouch Developer REST API (`https://app.autotouch.ai/api`), packaged for [LuaRocks](https://luarocks.org).

## Features

- Compatible with **Lua 5.1, 5.2, 5.3, and 5.4**
- Built-in pure-Lua JSON codec (no native C compiler required to install the rock)
- Default HTTPS transport via `luasec` (`ssl.https`) and `luasocket` (`socket.http`), plus injectable custom `transport` for OpenResty, embedded Lua runtimes, and offline unit tests
- Enforces Autotouch API contract rules client-side:
  - `PUT /leads/{id}` accepts scalar profile fields only and directs email/phone additions to `POST /leads/{id}/contact-channels`
  - `POST /leads/delete` and `POST /companies/delete` send the canonical `{"selection":{"mode":"ids","ids":[...]}}` body
  - `POST /companies/` and `PATCH /companies/{id}` convert numeric `employee_count` values to strings
  - `PATCH /companies/{id}` rejects `domain` mutations

## Installation

Install from LuaRocks:

```bash
luarocks install autotouch
```

For the default HTTPS transport (`ssl.https` / `socket.http`), also install `luasocket` and `luasec`:

```bash
luarocks install luasocket luasec
```

## Quick Start

Generate a scoped Developer API Key (`stk_...`) in Autotouch Settings (see the [API Quickstart](https://www.autotouch.ai/docs/api/quickstart)) and set `AUTOTOUCH_API_KEY`:

```lua
local autotouch = require("autotouch")

local client, err = autotouch.new({
  api_key = os.getenv("AUTOTOUCH_API_KEY"),
})
assert(client, tostring(err))

-- Verify credentials and granted scopes (GET /auth/check)
local auth, auth_err = client.auth:check()
assert(auth, tostring(auth_err))

-- Create a company (POST /companies/ — numeric employee_count is converted to string)
local company, comp_err = client.companies:create({
  name = "Acme Corp",
  domain = "acme.com",
  employee_count = 150,
})
assert(company, tostring(comp_err))

-- Create a lead (POST /leads/)
local lead, lead_err = client.leads:create({
  first_name = "Ada",
  last_name = "Lovelace",
  email = "ada@acme.com",
  company_domain = "acme.com",
})
assert(lead, tostring(lead_err))

-- Update scalar profile fields (PUT /leads/{id})
local updated, upd_err = client.leads:update(lead.id, {
  job_title = "VP of Sales",
})
assert(updated, tostring(upd_err))

-- Add email or phone contact channels (POST /leads/{id}/contact-channels)
local enriched, ch_err = client.leads:add_contact_channels(lead.id, {
  phones = { { number = "+14155550100" } },
})
assert(enriched, tostring(ch_err))

-- Query leads (POST /leads/query)
local page, query_err = client.leads:query({
  search = "acme.com",
  limit = 25,
})
assert(page, tostring(query_err))

-- Delete leads with canonical selection payload (POST /leads/delete)
local deleted, del_err = client.leads:delete({ lead.id })
assert(deleted, tostring(del_err))
```

## API Coverage

| Method | Endpoint | SDK Call |
| --- | --- | --- |
| `GET` | `/auth/check` | `client.auth:check()` / `client:check_auth()` |
| `POST` | `/leads/` | `client.leads:create(attrs)` |
| `GET` | `/leads/{id}` | `client.leads:get(lead_id)` |
| `PUT` | `/leads/{id}` | `client.leads:update(lead_id, scalar_attrs)` |
| `POST` | `/leads/{id}/contact-channels` | `client.leads:add_contact_channels(lead_id, channels)` |
| `POST` | `/leads/query` | `client.leads:query(params)` |
| `POST` | `/leads/delete` | `client.leads:delete(lead_ids)` |
| — | Helper (`query` + `update`/`create`) | `client.leads:upsert_by_email(email, attrs)` |
| `POST` | `/companies/` | `client.companies:create(attrs)` |
| `GET` | `/companies/{id}` | `client.companies:get(company_id, query_params)` |
| `PATCH` | `/companies/{id}` | `client.companies:update(company_id, attrs)` |
| `POST` | `/companies/query` | `client.companies:query(params)` |
| `POST` | `/companies/delete` | `client.companies:delete(company_ids)` |

## Custom HTTP Transport

Pass a `transport` function to integrate with OpenResty (`resty.http`), embedded Lua hosts, or unit tests:

```lua
local client = assert(autotouch.new({
  api_key = "stk_...",
  transport = function(req)
    -- req = { method, url, headers, body, timeout }
    -- return status_code (number), response_body (string), response_headers (table)
    return 200, '{"ok":true}', {}
  end,
}))
```

## Error Handling

Every method follows idiomatic Lua `result, err` returns. On failure, `result` is `nil` and `err` is a structured table with `__tostring`:

- `err.type`: `"validation_error"`, `"http_error"`, `"transport_error"`, `"encode_error"`, or `"decode_error"`
- `err.status`: HTTP status code (for `"http_error"` / `"decode_error"`)
- `err.message`: Human-readable message extracted from the response body
- `err.body`: Parsed error payload (when available)

## Development & Testing

```bash
luarocks lint autotouch-0.1.0-1.rockspec
luarocks make autotouch-0.1.0-1.rockspec
lua spec/autotouch_spec.lua
```

## Documentation & Links

- Website: https://www.autotouch.ai
- API Quickstart: https://www.autotouch.ai/docs/api/quickstart
- CLI Documentation: https://www.autotouch.ai/docs/api/cli

## License

MIT License — see [LICENSE](./LICENSE).
