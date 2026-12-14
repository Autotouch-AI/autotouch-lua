-- Unit tests for the official Autotouch AI Lua SDK.
-- Runnable directly with `lua spec/autotouch_spec.lua` (Lua 5.1-5.4) or `busted`.

-- Allow running directly from repository root before `luarocks make` as well as after installation.
package.path = "./src/?.lua;./src/?/init.lua;" .. package.path

local autotouch = require("autotouch")

-- Lightweight test harness that delegates to Busted if present, or runs standalone.
local is_busted = (type(_G.describe) == "function" and type(_G.it) == "function")
local passed = 0
local failed = 0
local failures = {}

local function eq(actual, expected, msg)
  if actual ~= expected then
    error(
      (msg and (msg .. ": ") or "")
        .. "expected "
        .. tostring(expected)
        .. ", got "
        .. tostring(actual),
      2
    )
  end
end

local function is_true(val, msg)
  if not val then
    error(msg or "expected truthy value, got false/nil", 2)
  end
end

local function is_nil(val, msg)
  if val ~= nil then
    error((msg and (msg .. ": ") or "") .. "expected nil, got " .. tostring(val), 2)
  end
end

local function contains(haystack, needle, msg)
  if type(haystack) ~= "string" or not string.find(haystack, needle, 1, true) then
    error(
      (msg and (msg .. ": ") or "")
        .. 'expected "'
        .. tostring(haystack)
        .. '" to contain "'
        .. tostring(needle)
        .. '"',
      2
    )
  end
end

local suite_describe = _G.describe
local suite_it = _G.it

if not is_busted then
  local current_suite = ""
  suite_describe = function(name, fn)
    current_suite = name
    fn()
  end
  suite_it = function(name, fn)
    local ok, err = pcall(fn)
    if ok then
      passed = passed + 1
      io.write("  PASS  " .. current_suite .. " > " .. name .. "\n")
    else
      failed = failed + 1
      failures[#failures + 1] = current_suite .. " > " .. name .. "\n        " .. tostring(err)
      io.write("  FAIL  " .. current_suite .. " > " .. name .. "\n        " .. tostring(err) .. "\n")
    end
  end
end

local function make_mock_client(handler, extra_opts)
  local calls = {}
  local opts = {
    api_key = "stk_test_key_123",
    transport = function(req)
      calls[#calls + 1] = req
      return handler(req, #calls)
    end,
  }
  if extra_opts then
    for k, v in pairs(extra_opts) do
      opts[k] = v
    end
  end
  local client, err = autotouch.new(opts)
  assert(client, tostring(err))
  return client, calls
end

suite_describe("autotouch.json", function()
  suite_it("encodes and decodes nested tables, integers, booleans, and unicode escapes", function()
    local payload = {
      name = 'Acme "Corp"\nLine 2',
      limit = 25,
      ratio = 1.5,
      active = true,
      disabled = false,
      ids = { "a", "b", "c" },
    }
    local encoded, err = autotouch.json.encode(payload)
    is_nil(err)
    contains(encoded, '"limit":25')
    contains(encoded, '"ids":["a","b","c"]')

    local decoded, derr = autotouch.json.decode(encoded)
    is_nil(derr)
    eq(decoded.name, payload.name)
    eq(decoded.limit, 25)
    eq(decoded.ratio, 1.5)
    eq(decoded.active, true)
    eq(decoded.disabled, false)
    eq(#decoded.ids, 3)
    eq(decoded.ids[2], "b")

    local uni, uerr = autotouch.json.decode('{"city":"Montr\\u00e9al","empty":null}')
    is_nil(uerr)
    eq(uni.city, "Montréal")
    is_nil(uni.empty)
  end)

  suite_it("returns an error on invalid JSON", function()
    local val, err = autotouch.json.decode("{invalid")
    is_nil(val)
    is_true(err ~= nil)
  end)
end)

suite_describe("autotouch.new", function()
  suite_it("rejects missing or blank API keys", function()
    local client, err = autotouch.new({ api_key = "   " })
    is_nil(client)
    eq(err.type, "validation_error")
    contains(err.message, "api_key")
  end)

  suite_it("normalizes base_url trailing slashes and sets Authorization headers", function()
    local client, calls = make_mock_client(function()
      return 200, '{"ok":true,"scopes":["leads:read"]}', {}
    end, { base_url = "https://custom.autotouch.ai/api///" })

    local res, err = client:check_auth()
    is_nil(err)
    eq(res.ok, true)
    eq(#calls, 1)
    eq(calls[1].method, "GET")
    eq(calls[1].url, "https://custom.autotouch.ai/api/auth/check")
    eq(calls[1].headers["Authorization"], "Bearer stk_test_key_123")
    eq(calls[1].headers["Accept"], "application/json")
    eq(calls[1].headers["User-Agent"], "autotouch-lua/" .. autotouch._VERSION)
    is_nil(calls[1].headers["Content-Type"])
  end)
end)

suite_describe("auth", function()
  suite_it("calls GET /auth/check via client.auth:check()", function()
    local client, calls = make_mock_client(function()
      return 200, '{"authenticated":true,"workspace_id":"ws_1"}', {}
    end)

    local res, err = client.auth:check()
    is_nil(err)
    eq(res.authenticated, true)
    eq(res.workspace_id, "ws_1")
    eq(calls[1].method, "GET")
    eq(calls[1].url, "https://app.autotouch.ai/api/auth/check")
  end)
end)

suite_describe("leads", function()
  suite_it("creates a lead via POST /leads/", function()
    local client, calls = make_mock_client(function()
      return 201, '{"id":"lead_1","first_name":"Ada","email":"ada@acme.com"}', {}
    end)

    local res, err = client.leads:create({
      first_name = "Ada",
      last_name = "Lovelace",
      email = "ada@acme.com",
    })
    is_nil(err)
    eq(res.id, "lead_1")
    eq(calls[1].method, "POST")
    eq(calls[1].url, "https://app.autotouch.ai/api/leads/")
    eq(calls[1].headers["Content-Type"], "application/json")

    local sent = autotouch.json.decode(calls[1].body)
    eq(sent.first_name, "Ada")
    eq(sent.email, "ada@acme.com")
  end)

  suite_it("gets a lead by ID via GET /leads/{id} with URL encoding", function()
    local client, calls = make_mock_client(function()
      return 200, '{"id":"lead/42","first_name":"Ada"}', {}
    end)

    local res, err = client.leads:get("lead/42")
    is_nil(err)
    eq(res.first_name, "Ada")
    eq(calls[1].method, "GET")
    eq(calls[1].url, "https://app.autotouch.ai/api/leads/lead%2F42")
  end)

  suite_it("updates scalar lead fields via PUT /leads/{id}", function()
    local client, calls = make_mock_client(function()
      return 200, '{"id":"lead_1","job_title":"VP Sales"}', {}
    end)

    local res, err = client.leads:update("lead_1", { job_title = "VP Sales" })
    is_nil(err)
    eq(res.job_title, "VP Sales")
    eq(calls[1].method, "PUT")
    eq(calls[1].url, "https://app.autotouch.ai/api/leads/lead_1")
    local sent = autotouch.json.decode(calls[1].body)
    eq(sent.job_title, "VP Sales")
  end)

  suite_it("rejects contact channel fields in PUT /leads/{id}", function()
    local client, calls = make_mock_client(function()
      return 200, "{}", {}
    end)

    local blocked_fields = {
      "email",
      "emails",
      "email_addresses",
      "phone",
      "phone_numbers",
    }
    for i = 1, #blocked_fields do
      local payload = {}
      payload[blocked_fields[i]] = "value"
      local res, err = client.leads:update("lead_1", payload)
      is_nil(res)
      eq(err.type, "validation_error")
      contains(err.message, "add_contact_channels")
    end
    eq(#calls, 0, "no HTTP request should be sent for rejected contact channel updates")
  end)

  suite_it("adds contact channels via POST /leads/{id}/contact-channels", function()
    local client, calls = make_mock_client(function()
      return 200, '{"id":"lead_1","email_addresses":[{"address":"ada@acme.com"}]}', {}
    end)

    local res, err = client.leads:add_contact_channels("lead_1", {
      emails = { { address = "ada@acme.com", is_primary = true } },
      phones = { { number = "+14155550100" } },
    })
    is_nil(err)
    eq(res.id, "lead_1")
    eq(calls[1].method, "POST")
    eq(calls[1].url, "https://app.autotouch.ai/api/leads/lead_1/contact-channels")

    local bad1, err1 = client.leads:add_contact_channels("lead_1", {})
    is_nil(bad1)
    eq(err1.type, "validation_error")

    local bad2, err2 = client.leads:add_contact_channels("lead_1", {
      emails = { "a@b.com" },
      email_addresses = { "a@b.com" },
    })
    is_nil(bad2)
    eq(err2.type, "validation_error")
  end)

  suite_it("queries leads via POST /leads/query with pagination defaults", function()
    local client, calls = make_mock_client(function()
      return 200, '{"leads":[],"next_cursor":null}', {}
    end)

    local res, err = client.leads:query({ search = "acme.com", limit = 50, cursor = "cur_1" })
    is_nil(err)
    eq(#res.leads, 0)
    eq(calls[1].method, "POST")
    eq(calls[1].url, "https://app.autotouch.ai/api/leads/query")
    local sent = autotouch.json.decode(calls[1].body)
    eq(sent.search, "acme.com")
    eq(sent.pagination.limit, 50)
    eq(sent.pagination.cursor, "cur_1")
    is_nil(sent.limit)
    is_nil(sent.cursor)

    local _, err_def = client.leads:query()
    is_nil(err_def)
    local sent_def = autotouch.json.decode(calls[2].body)
    eq(sent_def.pagination.limit, 25)
  end)

  suite_it("upserts a lead by email (updates scalar fields on match, creates on miss)", function()
    local client, calls = make_mock_client(function(req, n)
      if n == 1 then
        return 200, '{"leads":[{"id":"lead_9","email_addresses":[{"address":"Ada@Acme.com"}]}]}', {}
      elseif n == 2 then
        return 200, '{"id":"lead_9","job_title":"CRO"}', {}
      elseif n == 3 then
        return 200, '{"leads":[]}', {}
      else
        return 201, '{"id":"lead_10","email":"new@acme.com"}', {}
      end
    end)

    local updated, err1 = client.leads:upsert_by_email("ada@acme.com", {
      job_title = "CRO",
      email = "ada@acme.com",
    })
    is_nil(err1)
    eq(updated.id, "lead_9")
    eq(calls[2].method, "PUT")
    eq(calls[2].url, "https://app.autotouch.ai/api/leads/lead_9")
    local update_body = autotouch.json.decode(calls[2].body)
    eq(update_body.job_title, "CRO")
    is_nil(update_body.email)

    local created, err2 = client.leads:upsert_by_email("new@acme.com", { first_name = "Grace" })
    is_nil(err2)
    eq(created.id, "lead_10")
    eq(calls[4].method, "POST")
    eq(calls[4].url, "https://app.autotouch.ai/api/leads/")
    local create_body = autotouch.json.decode(calls[4].body)
    eq(create_body.email, "new@acme.com")
    eq(create_body.first_name, "Grace")
  end)

  suite_it("deletes leads via POST /leads/delete with canonical selection payload", function()
    local client, calls = make_mock_client(function()
      return 200, '{"deleted":2}', {}
    end)

    local res, err = client.leads:delete({ "lead_1", "lead_2" })
    is_nil(err)
    eq(res.deleted, 2)
    eq(calls[1].method, "POST")
    eq(calls[1].url, "https://app.autotouch.ai/api/leads/delete")
    local sent = autotouch.json.decode(calls[1].body)
    eq(sent.selection.mode, "ids")
    eq(#sent.selection.ids, 2)
    eq(sent.selection.ids[1], "lead_1")
    eq(sent.selection.ids[2], "lead_2")

    local _, err_single = client.leads:delete("lead_3")
    is_nil(err_single)
    local sent_single = autotouch.json.decode(calls[2].body)
    eq(sent_single.selection.mode, "ids")
    eq(sent_single.selection.ids[1], "lead_3")

    local bad, bad_err = client.leads:delete({})
    is_nil(bad)
    eq(bad_err.type, "validation_error")
  end)
end)

suite_describe("companies", function()
  suite_it("creates a company via POST /companies/ with string employee_count", function()
    local client, calls = make_mock_client(function()
      return 201, '{"id":"comp_1","name":"Acme","employee_count":"150"}', {}
    end)

    local res, err = client.companies:create({
      name = "Acme",
      domain = "acme.com",
      employee_count = 150,
    })
    is_nil(err)
    eq(res.id, "comp_1")
    eq(calls[1].method, "POST")
    eq(calls[1].url, "https://app.autotouch.ai/api/companies/")
    local sent = autotouch.json.decode(calls[1].body)
    eq(type(sent.employee_count), "string")
    eq(sent.employee_count, "150")
  end)

  suite_it("gets a company via GET /companies/{id} with query parameters", function()
    local client, calls = make_mock_client(function()
      return 200, '{"id":"comp_1","name":"Acme"}', {}
    end)

    local res, err = client.companies:get("comp_1", {
      include_custom_fields = true,
      include_relationships = true,
    })
    is_nil(err)
    eq(res.name, "Acme")
    eq(calls[1].method, "GET")
    eq(
      calls[1].url,
      "https://app.autotouch.ai/api/companies/comp_1?include_custom_fields=true&include_relationships=true"
    )
  end)

  suite_it("updates a company via PATCH /companies/{id}, rejecting domain and stringifying employee_count", function()
    local client, calls = make_mock_client(function()
      return 200, '{"id":"comp_1","employee_count":"250"}', {}
    end)

    local bad, bad_err = client.companies:update("comp_1", {
      name = "Acme Corp",
      domain = "new-acme.com",
    })
    is_nil(bad)
    eq(bad_err.type, "validation_error")
    contains(bad_err.message, "domain")
    eq(#calls, 0)

    local res, err = client.companies:update("comp_1", {
      name = "Acme Corp",
      employee_count = 250,
    })
    is_nil(err)
    eq(res.employee_count, "250")
    eq(calls[1].method, "PATCH")
    eq(calls[1].url, "https://app.autotouch.ai/api/companies/comp_1")
    local sent = autotouch.json.decode(calls[1].body)
    eq(sent.employee_count, "250")
    is_nil(sent.domain)
  end)

  suite_it("queries companies via POST /companies/query with defaults", function()
    local client, calls = make_mock_client(function()
      return 200, '{"companies":[]}', {}
    end)

    local res, err = client.companies:query({ search = "acme" })
    is_nil(err)
    eq(#res.companies, 0)
    eq(calls[1].method, "POST")
    eq(calls[1].url, "https://app.autotouch.ai/api/companies/query")
    local sent = autotouch.json.decode(calls[1].body)
    eq(sent.qualified_only, false)
    eq(sent.limit, 25)
    eq(sent.search, "acme")
  end)

  suite_it("deletes companies via POST /companies/delete with canonical selection payload", function()
    local client, calls = make_mock_client(function()
      return 200, '{"deleted":1}', {}
    end)

    local res, err = client.companies:delete("comp_1")
    is_nil(err)
    eq(res.deleted, 1)
    eq(calls[1].method, "POST")
    eq(calls[1].url, "https://app.autotouch.ai/api/companies/delete")
    local sent = autotouch.json.decode(calls[1].body)
    eq(sent.selection.mode, "ids")
    eq(sent.selection.ids[1], "comp_1")
  end)
end)

suite_describe("error handling", function()
  suite_it("returns structured http_error for non-2xx API responses", function()
    local client = make_mock_client(function()
      return 401, '{"detail":"Invalid API key"}', {}
    end)

    local res, err = client.auth:check()
    is_nil(res)
    eq(err.type, "http_error")
    eq(err.status, 401)
    eq(err.message, "Invalid API key")
    contains(tostring(err), "401")
    contains(tostring(err), "Invalid API key")
  end)

  suite_it("extracts FastAPI validation detail array messages", function()
    local client = make_mock_client(function()
      return 422, '{"detail":[{"loc":["body","email"],"msg":"value is not a valid email address"}]}', {}
    end)

    local res, err = client.leads:create({ email = "not-an-email" })
    is_nil(res)
    eq(err.type, "http_error")
    eq(err.status, 422)
    eq(err.message, "value is not a valid email address")
  end)

  suite_it("returns transport_error when transport fails", function()
    local client = make_mock_client(function()
      return nil, "connection refused"
    end)

    local res, err = client.auth:check()
    is_nil(res)
    eq(err.type, "transport_error")
    contains(err.message, "connection refused")
  end)

  suite_it("returns decode_error on malformed JSON 200 response and empty table on 204", function()
    local client = make_mock_client(function(_, n)
      if n == 1 then
        return 200, "not json", {}
      end
      return 204, "", {}
    end)

    local res1, err1 = client.auth:check()
    is_nil(res1)
    eq(err1.type, "decode_error")

    local res2, err2 = client.auth:check()
    is_nil(err2)
    eq(type(res2), "table")
  end)
end)

if not is_busted then
  io.write(string.format("\nSummary: %d passed, %d failed\n", passed, failed))
  if failed > 0 then
    os.exit(1)
  end
end
