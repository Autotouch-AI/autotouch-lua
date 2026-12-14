--- Official Lua SDK for Autotouch AI (https://www.autotouch.ai).
-- Compatible with Lua 5.1, 5.2, 5.3, and 5.4.
-- @module autotouch

local autotouch = {
  _VERSION = "0.1.0",
  DEFAULT_BASE_URL = "https://app.autotouch.ai/api",
  DEFAULT_TIMEOUT = 30,
}

local type = type
local pairs = pairs
local ipairs = ipairs
local tostring = tostring
local tonumber = tonumber
local setmetatable = setmetatable
local getmetatable = getmetatable
local math_floor = math.floor
local math_huge = math.huge
local string_byte = string.byte
local string_char = string.char
local string_find = string.find
local string_format = string.format
local string_gsub = string.gsub
local string_lower = string.lower
local string_match = string.match
local string_sub = string.sub
local table_concat = table.concat
local table_sort = table.sort

-- ============================================================================
-- Error helpers
-- ============================================================================

local ERROR_MT = {
  __tostring = function(err)
    if err.status then
      return string_format("AutotouchError[%s %s]: %s", err.type, tostring(err.status), tostring(err.message))
    end
    return string_format("AutotouchError[%s]: %s", err.type, tostring(err.message))
  end,
}

local function make_error(err_type, message, extra)
  local err = {
    type = err_type,
    message = message,
  }
  if extra then
    for k, v in pairs(extra) do
      err[k] = v
    end
  end
  return setmetatable(err, ERROR_MT)
end

local function validation_error(message)
  return make_error("validation_error", message)
end

-- ============================================================================
-- Built-in pure-Lua JSON codec (Lua 5.1-5.4 compatible, no bitwise ops)
-- ============================================================================

local json = {}
local NULL_SENTINEL = setmetatable({}, {
  __tostring = function()
    return "null"
  end,
})
local ARRAY_MT = {}

json.null = NULL_SENTINEL

function json.array(tbl)
  return setmetatable(tbl or {}, ARRAY_MT)
end

local ESCAPE_MAP = {
  ['"'] = '\\"',
  ["\\"] = "\\\\",
  ["\b"] = "\\b",
  ["\f"] = "\\f",
  ["\n"] = "\\n",
  ["\r"] = "\\r",
  ["\t"] = "\\t",
}

local function escape_json_string(str)
  local escaped = string_gsub(str, '[%z\1-\31\\"]', function(ch)
    return ESCAPE_MAP[ch] or string_format("\\u%04x", string_byte(ch))
  end)
  return '"' .. escaped .. '"'
end

local function is_integer(n)
  return type(n) == "number" and n == n and n ~= math_huge and n ~= -math_huge and math_floor(n) == n
end

local function is_array(tbl)
  if getmetatable(tbl) == ARRAY_MT then
    return true
  end
  local count = 0
  local max_idx = 0
  for k, _ in pairs(tbl) do
    if type(k) ~= "number" or not is_integer(k) or k < 1 then
      return false
    end
    count = count + 1
    if k > max_idx then
      max_idx = k
    end
  end
  return count > 0 and count == max_idx
end

local function encode_value(val, seen)
  local vtype = type(val)
  if val == nil or val == NULL_SENTINEL then
    return "null"
  elseif vtype == "boolean" then
    return val and "true" or "false"
  elseif vtype == "number" then
    if val ~= val or val == math_huge or val == -math_huge then
      return nil, "cannot encode NaN or Infinity as JSON"
    end
    if is_integer(val) and val >= -9007199254740992 and val <= 9007199254740992 then
      return string_format("%.0f", val)
    end
    return string_format("%.14g", val)
  elseif vtype == "string" then
    return escape_json_string(val)
  elseif vtype == "table" then
    if seen[val] then
      return nil, "cannot encode circular table as JSON"
    end
    seen[val] = true
    local out
    if is_array(val) then
      local items = {}
      local n = #val
      for i = 1, n do
        local encoded, err = encode_value(val[i], seen)
        if not encoded then
          seen[val] = nil
          return nil, err
        end
        items[i] = encoded
      end
      out = "[" .. table_concat(items, ",") .. "]"
    else
      local keys = {}
      for k, _ in pairs(val) do
        if type(k) ~= "string" then
          seen[val] = nil
          return nil, "JSON object keys must be strings"
        end
        keys[#keys + 1] = k
      end
      table_sort(keys)
      local pairs_out = {}
      for i = 1, #keys do
        local k = keys[i]
        local encoded, err = encode_value(val[k], seen)
        if not encoded then
          seen[val] = nil
          return nil, err
        end
        pairs_out[i] = escape_json_string(k) .. ":" .. encoded
      end
      out = "{" .. table_concat(pairs_out, ",") .. "}"
    end
    seen[val] = nil
    return out
  else
    return nil, "unsupported JSON value type: " .. vtype
  end
end

function json.encode(val)
  return encode_value(val, {})
end

local function codepoint_to_utf8(cp)
  if cp <= 0x7F then
    return string_char(cp)
  elseif cp <= 0x7FF then
    local b1 = 0xC0 + math_floor(cp / 0x40)
    local b2 = 0x80 + (cp % 0x40)
    return string_char(b1, b2)
  elseif cp <= 0xFFFF then
    local b1 = 0xE0 + math_floor(cp / 0x1000)
    local b2 = 0x80 + (math_floor(cp / 0x40) % 0x40)
    local b3 = 0x80 + (cp % 0x40)
    return string_char(b1, b2, b3)
  elseif cp <= 0x10FFFF then
    local b1 = 0xF0 + math_floor(cp / 0x40000)
    local b2 = 0x80 + (math_floor(cp / 0x1000) % 0x40)
    local b3 = 0x80 + (math_floor(cp / 0x40) % 0x40)
    local b4 = 0x80 + (cp % 0x40)
    return string_char(b1, b2, b3, b4)
  end
  return nil
end

local UNESCAPE_MAP = {
  ['"'] = '"',
  ["\\"] = "\\",
  ["/"] = "/",
  ["b"] = "\b",
  ["f"] = "\f",
  ["n"] = "\n",
  ["r"] = "\r",
  ["t"] = "\t",
}

function json.decode(str)
  if type(str) ~= "string" then
    return nil, "JSON input must be a string"
  end
  local len = #str
  local pos = 1

  local function skip_ws()
    while pos <= len do
      local b = string_byte(str, pos)
      if b == 32 or b == 9 or b == 10 or b == 13 then
        pos = pos + 1
      else
        break
      end
    end
  end

  local parse_value

  local function parse_string()
    pos = pos + 1 -- skip opening quote
    local buf = {}
    local start = pos
    while pos <= len do
      local b = string_byte(str, pos)
      if b == 34 then -- '"'
        if pos > start then
          buf[#buf + 1] = string_sub(str, start, pos - 1)
        end
        pos = pos + 1
        return table_concat(buf)
      elseif b == 92 then -- '\'
        if pos > start then
          buf[#buf + 1] = string_sub(str, start, pos - 1)
        end
        pos = pos + 1
        if pos > len then
          return nil, "unterminated escape sequence in JSON string"
        end
        local esc = string_sub(str, pos, pos)
        if esc == "u" then
          local hex = string_sub(str, pos + 1, pos + 4)
          if #hex < 4 or not string_match(hex, "^%x%x%x%x$") then
            return nil, "invalid unicode escape in JSON string"
          end
          local cp = tonumber(hex, 16)
          pos = pos + 5
          -- Handle UTF-16 surrogate pair
          if cp >= 0xD800 and cp <= 0xDBFF then
            if string_sub(str, pos, pos + 1) == "\\u" then
              local hex2 = string_sub(str, pos + 2, pos + 5)
              if #hex2 == 4 and string_match(hex2, "^%x%x%x%x$") then
                local low = tonumber(hex2, 16)
                if low >= 0xDC00 and low <= 0xDFFF then
                  cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                  pos = pos + 6
                end
              end
            end
          end
          local utf8_ch = codepoint_to_utf8(cp)
          if not utf8_ch then
            return nil, "invalid unicode codepoint in JSON string"
          end
          buf[#buf + 1] = utf8_ch
          start = pos
        else
          local mapped = UNESCAPE_MAP[esc]
          if not mapped then
            return nil, "invalid escape character in JSON string: \\" .. esc
          end
          buf[#buf + 1] = mapped
          pos = pos + 1
          start = pos
        end
      elseif b < 32 then
        return nil, "unescaped control character in JSON string"
      else
        pos = pos + 1
      end
    end
    return nil, "unterminated JSON string"
  end

  local function parse_number()
    local s, e = string_find(str, "^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
    if not s then
      return nil, "invalid JSON number at position " .. tostring(pos)
    end
    local num_str = string_sub(str, s, e)
    -- Reject leading zeros like 01 or trailing dot like 1.
    if string_match(num_str, "^-?0%d") or string_match(num_str, "%.$") or string_match(num_str, "[eE][+-]?$") then
      return nil, "malformed JSON number: " .. num_str
    end
    local n = tonumber(num_str)
    if not n then
      return nil, "unable to parse JSON number: " .. num_str
    end
    pos = e + 1
    return n
  end

  local function parse_array()
    pos = pos + 1 -- skip '['
    local arr = {}
    skip_ws()
    if pos <= len and string_byte(str, pos) == 93 then -- ']'
      pos = pos + 1
      return arr
    end
    local idx = 1
    while true do
      skip_ws()
      local val, err = parse_value()
      if err then
        return nil, err
      end
      arr[idx] = val
      idx = idx + 1
      skip_ws()
      if pos > len then
        return nil, "unterminated JSON array"
      end
      local b = string_byte(str, pos)
      if b == 93 then -- ']'
        pos = pos + 1
        return arr
      elseif b == 44 then -- ','
        pos = pos + 1
      else
        return nil, "expected ',' or ']' in JSON array at position " .. tostring(pos)
      end
    end
  end

  local function parse_object()
    pos = pos + 1 -- skip '{'
    local obj = {}
    skip_ws()
    if pos <= len and string_byte(str, pos) == 125 then -- '}'
      pos = pos + 1
      return obj
    end
    while true do
      skip_ws()
      if pos > len or string_byte(str, pos) ~= 34 then
        return nil, "expected string key in JSON object at position " .. tostring(pos)
      end
      local key, kerr = parse_string()
      if kerr then
        return nil, kerr
      end
      skip_ws()
      if pos > len or string_byte(str, pos) ~= 58 then -- ':'
        return nil, "expected ':' after key in JSON object at position " .. tostring(pos)
      end
      pos = pos + 1
      skip_ws()
      local val, verr = parse_value()
      if verr then
        return nil, verr
      end
      obj[key] = val
      skip_ws()
      if pos > len then
        return nil, "unterminated JSON object"
      end
      local b = string_byte(str, pos)
      if b == 125 then -- '}'
        pos = pos + 1
        return obj
      elseif b == 44 then -- ','
        pos = pos + 1
      else
        return nil, "expected ',' or '}' in JSON object at position " .. tostring(pos)
      end
    end
  end

  parse_value = function()
    skip_ws()
    if pos > len then
      return nil, "unexpected end of JSON input"
    end
    local b = string_byte(str, pos)
    if b == 123 then -- '{'
      return parse_object()
    elseif b == 91 then -- '['
      return parse_array()
    elseif b == 34 then -- '"'
      return parse_string()
    elseif b == 45 or (b >= 48 and b <= 57) then
      return parse_number()
    elseif string_sub(str, pos, pos + 3) == "true" then
      pos = pos + 4
      return true
    elseif string_sub(str, pos, pos + 4) == "false" then
      pos = pos + 5
      return false
    elseif string_sub(str, pos, pos + 3) == "null" then
      pos = pos + 4
      return nil
    else
      return nil, "unexpected character in JSON at position " .. tostring(pos)
    end
  end

  local result, err = parse_value()
  if err then
    return nil, err
  end
  skip_ws()
  if pos <= len then
    return nil, "trailing characters after JSON value at position " .. tostring(pos)
  end
  return result, nil
end

autotouch.json = json

-- ============================================================================
-- Validation, normalization, and URL helpers
-- ============================================================================

local function trim(s)
  return string_match(s, "^%s*(.-)%s*$")
end

local function normalize_id(value, field_name)
  if type(value) ~= "string" then
    return nil, validation_error(field_name .. " must be a non-empty string.")
  end
  local cleaned = trim(value)
  if cleaned == "" then
    return nil, validation_error(field_name .. " must be a non-empty string.")
  end
  return cleaned
end

local function normalize_ids(value, field_name)
  if type(value) == "string" then
    local id, err = normalize_id(value, field_name)
    if err then
      return nil, err
    end
    return { id }
  end
  if type(value) ~= "table" then
    return nil, validation_error(field_name .. " must be a non-empty string or array of strings.")
  end
  local ids = {}
  local count = #value
  if count == 0 then
    return nil, validation_error(field_name .. " must contain at least one ID.")
  end
  for i = 1, count do
    local id, err = normalize_id(value[i], field_name .. "[" .. tostring(i) .. "]")
    if err then
      return nil, err
    end
    ids[i] = id
  end
  return ids
end

local function shallow_copy(tbl)
  local copy = {}
  for k, v in pairs(tbl) do
    copy[k] = v
  end
  return copy
end

local function stringify_employee_count(body)
  local ec = body.employee_count
  if type(ec) == "number" then
    if is_integer(ec) then
      body.employee_count = string_format("%.0f", ec)
    else
      body.employee_count = tostring(ec)
    end
  end
  return body
end

local function percent_encode(str)
  return string_gsub(tostring(str), "([^%w%-_%.~])", function(c)
    return string_format("%%%02X", string_byte(c))
  end)
end

local function build_query_string(params)
  if type(params) ~= "table" then
    return ""
  end
  local keys = {}
  for k, v in pairs(params) do
    if v ~= nil then
      keys[#keys + 1] = tostring(k)
    end
  end
  if #keys == 0 then
    return ""
  end
  table_sort(keys)
  local parts = {}
  for i = 1, #keys do
    local k = keys[i]
    local v = params[k]
    local str_v
    if type(v) == "boolean" then
      str_v = v and "true" or "false"
    else
      str_v = tostring(v)
    end
    parts[i] = percent_encode(k) .. "=" .. percent_encode(str_v)
  end
  return "?" .. table_concat(parts, "&")
end

-- ============================================================================
-- Default HTTP transport (LuaSec ssl.https / LuaSocket socket.http)
-- ============================================================================

local function default_transport(req)
  local ok_ltn12, ltn12 = pcall(require, "ltn12")
  if not ok_ltn12 then
    return nil, "Default HTTP transport requires luasocket (ltn12). Install with: luarocks install luasocket luasec"
  end

  local is_https = string_sub(req.url, 1, 8) == "https://"
  local mod_name = is_https and "ssl.https" or "socket.http"
  local ok_http, http_mod = pcall(require, mod_name)
  if not ok_http then
    return nil, "Default HTTP transport requires " .. mod_name .. ". Install with: luarocks install luasocket luasec"
  end

  local headers = shallow_copy(req.headers or {})
  local source
  if req.body ~= nil then
    headers["Content-Length"] = tostring(#req.body)
    source = ltn12.source.string(req.body)
  else
    headers["Content-Length"] = "0"
  end

  if req.timeout then
    http_mod.TIMEOUT = req.timeout
  end

  local chunks = {}
  local ok, status, resp_headers = http_mod.request({
    url = req.url,
    method = req.method,
    headers = headers,
    source = source,
    sink = ltn12.sink.table(chunks),
  })

  if not ok then
    return nil, tostring(status or "network request failed")
  end

  local numeric_status = tonumber(status)
  if not numeric_status then
    return nil, "unexpected HTTP status: " .. tostring(status)
  end

  return numeric_status, table_concat(chunks), resp_headers
end

-- ============================================================================
-- HTTP response error extraction
-- ============================================================================

local function extract_error_message(parsed, raw_body, status)
  if type(parsed) == "table" then
    if type(parsed.detail) == "string" and parsed.detail ~= "" then
      return parsed.detail
    end
    if type(parsed.detail) == "table" and type(parsed.detail[1]) == "table" and type(parsed.detail[1].msg) == "string" then
      return parsed.detail[1].msg
    end
    if type(parsed.message) == "string" and parsed.message ~= "" then
      return parsed.message
    end
    if type(parsed.error) == "string" and parsed.error ~= "" then
      return parsed.error
    end
    if type(parsed.error) == "table" and type(parsed.error.message) == "string" and parsed.error.message ~= "" then
      return parsed.error.message
    end
  end
  if type(raw_body) == "string" and trim(raw_body) ~= "" then
    return trim(raw_body)
  end
  return "HTTP " .. tostring(status)
end

-- ============================================================================
-- Contact-channel field guards & lead matching helpers
-- ============================================================================

local CONTACT_CHANNEL_FIELDS = {
  email = true,
  emails = true,
  email_addresses = true,
  emailAddresses = true,
  phone = true,
  phones = true,
  phone_number = true,
  primary_phone = true,
  phone_numbers = true,
  phoneNumbers = true,
}

local function reject_contact_channel_fields(body)
  for k, _ in pairs(body) do
    if CONTACT_CHANNEL_FIELDS[k] then
      return validation_error(
        'Field "' .. tostring(k) .. '" cannot be updated via PUT /leads/{id}. Use client.leads:add_contact_channels(id, channels) instead.'
      )
    end
  end
  return nil
end

local function validate_contact_channels(body)
  local has_emails_short = body.emails ~= nil
  local has_emails_long = body.email_addresses ~= nil or body.emailAddresses ~= nil
  local has_phones_short = body.phones ~= nil
  local has_phones_long = body.phone_numbers ~= nil or body.phoneNumbers ~= nil

  local has_emails = has_emails_short or has_emails_long
  local has_phones = has_phones_short or has_phones_long

  if not has_emails and not has_phones then
    return validation_error("Provide at least one of emails, email_addresses, phones, or phone_numbers.")
  end
  if has_emails_short and has_emails_long then
    return validation_error("Provide emails or email_addresses, not both.")
  end
  if has_phones_short and has_phones_long then
    return validation_error("Provide phones or phone_numbers, not both.")
  end
  return nil
end

local function email_matches_lead(lead, target_lower)
  if type(lead) ~= "table" then
    return false
  end
  if type(lead.email) == "string" and string_lower(trim(lead.email)) == target_lower then
    return true
  end
  if type(lead.email_addresses) == "table" then
    for i = 1, #lead.email_addresses do
      local entry = lead.email_addresses[i]
      if type(entry) == "string" then
        if string_lower(trim(entry)) == target_lower then
          return true
        end
      elseif type(entry) == "table" then
        local addr = entry.address or entry.email or entry.value
        if type(addr) == "string" and string_lower(trim(addr)) == target_lower then
          return true
        end
      end
    end
  end
  return false
end

local function find_matching_lead(leads, target_lower)
  if type(leads) ~= "table" then
    return nil, nil
  end
  for i = 1, #leads do
    local lead = leads[i]
    if email_matches_lead(lead, target_lower) then
      local raw_id = lead.id or lead._id
      if type(raw_id) == "string" and trim(raw_id) ~= "" then
        return trim(raw_id), lead
      end
    end
  end
  return nil, nil
end

-- ============================================================================
-- Resource namespaces
-- ============================================================================

local Auth = {}
Auth.__index = Auth

function Auth:check()
  return self._client:request("GET", "/auth/check")
end

local Leads = {}
Leads.__index = Leads

function Leads:create(attrs)
  if type(attrs) ~= "table" then
    return nil, validation_error("attrs must be a table.")
  end
  return self._client:request("POST", "/leads/", { body = shallow_copy(attrs) })
end

function Leads:get(lead_id)
  local id, err = normalize_id(lead_id, "lead_id")
  if err then
    return nil, err
  end
  return self._client:request("GET", "/leads/" .. percent_encode(id))
end

function Leads:update(lead_id, attrs)
  local id, err = normalize_id(lead_id, "lead_id")
  if err then
    return nil, err
  end
  if type(attrs) ~= "table" then
    return nil, validation_error("attrs must be a table.")
  end
  local body = shallow_copy(attrs)
  local guard_err = reject_contact_channel_fields(body)
  if guard_err then
    return nil, guard_err
  end
  return self._client:request("PUT", "/leads/" .. percent_encode(id), { body = body })
end

function Leads:add_contact_channels(lead_id, channels)
  local id, err = normalize_id(lead_id, "lead_id")
  if err then
    return nil, err
  end
  if type(channels) ~= "table" then
    return nil, validation_error("channels must be a table.")
  end
  local body = shallow_copy(channels)
  local verr = validate_contact_channels(body)
  if verr then
    return nil, verr
  end
  return self._client:request("POST", "/leads/" .. percent_encode(id) .. "/contact-channels", { body = body })
end

function Leads:query(params)
  if params ~= nil and type(params) ~= "table" then
    return nil, validation_error("params must be a table.")
  end
  local body = shallow_copy(params or {})
  local pagination = {}
  if type(body.pagination) == "table" then
    pagination = shallow_copy(body.pagination)
  end
  if body.limit ~= nil then
    pagination.limit = body.limit
    body.limit = nil
  end
  if body.cursor ~= nil then
    pagination.cursor = body.cursor
    body.cursor = nil
  end
  if pagination.limit == nil then
    pagination.limit = 25
  end
  if not is_integer(pagination.limit) or pagination.limit < 1 then
    return nil, validation_error("limit must be an integer greater than or equal to 1.")
  end
  body.pagination = pagination
  return self._client:request("POST", "/leads/query", { body = body })
end

function Leads:upsert_by_email(email, attrs)
  local normalized_email, err = normalize_id(email, "email")
  if err then
    return nil, err
  end
  if attrs ~= nil and type(attrs) ~= "table" then
    return nil, validation_error("attrs must be a table.")
  end
  local page, qerr = self:query({ search = normalized_email, limit = 25 })
  if qerr then
    return nil, qerr
  end
  local target_lower = string_lower(normalized_email)
  local existing_id, existing_lead = find_matching_lead(page and page.leads, target_lower)
  local input = shallow_copy(attrs or {})

  if existing_id then
    local scalar_updates = {}
    local has_updates = false
    for k, v in pairs(input) do
      if not CONTACT_CHANNEL_FIELDS[k] and k ~= "custom_fields" then
        scalar_updates[k] = v
        has_updates = true
      end
    end
    if has_updates then
      return self:update(existing_id, scalar_updates)
    end
    return existing_lead, nil
  end

  input.email = normalized_email
  return self:create(input)
end

function Leads:delete(lead_ids)
  local ids, err = normalize_ids(lead_ids, "lead_ids")
  if err then
    return nil, err
  end
  local payload = {
    selection = {
      mode = "ids",
      ids = ids,
    },
  }
  return self._client:request("POST", "/leads/delete", { body = payload })
end

local Companies = {}
Companies.__index = Companies

function Companies:create(attrs)
  if type(attrs) ~= "table" then
    return nil, validation_error("attrs must be a table.")
  end
  local body = stringify_employee_count(shallow_copy(attrs))
  return self._client:request("POST", "/companies/", { body = body })
end

function Companies:get(company_id, query_params)
  local id, err = normalize_id(company_id, "company_id")
  if err then
    return nil, err
  end
  if query_params ~= nil and type(query_params) ~= "table" then
    return nil, validation_error("query_params must be a table.")
  end
  return self._client:request("GET", "/companies/" .. percent_encode(id), { query = query_params })
end

function Companies:update(company_id, attrs)
  local id, err = normalize_id(company_id, "company_id")
  if err then
    return nil, err
  end
  if type(attrs) ~= "table" then
    return nil, validation_error("attrs must be a table.")
  end
  if attrs.domain ~= nil then
    return nil, validation_error('Field "domain" cannot be updated via PATCH /companies/{id}.')
  end
  local body = stringify_employee_count(shallow_copy(attrs))
  return self._client:request("PATCH", "/companies/" .. percent_encode(id), { body = body })
end

function Companies:query(params)
  if params ~= nil and type(params) ~= "table" then
    return nil, validation_error("params must be a table.")
  end
  local body = shallow_copy(params or {})
  if body.qualified_only == nil then
    body.qualified_only = false
  else
    body.qualified_only = not not body.qualified_only
  end
  if body.limit == nil then
    body.limit = 25
  end
  if not is_integer(body.limit) or body.limit < 1 then
    return nil, validation_error("limit must be an integer greater than or equal to 1.")
  end
  return self._client:request("POST", "/companies/query", { body = body })
end

function Companies:delete(company_ids)
  local ids, err = normalize_ids(company_ids, "company_ids")
  if err then
    return nil, err
  end
  local payload = {
    selection = {
      mode = "ids",
      ids = ids,
    },
  }
  return self._client:request("POST", "/companies/delete", { body = payload })
end

-- ============================================================================
-- Client
-- ============================================================================

local Client = {}
Client.__index = Client

function Client:request(method, path, opts)
  opts = opts or {}
  local query_str = build_query_string(opts.query)
  local url = self.base_url .. path .. query_str

  local headers = {
    ["Authorization"] = "Bearer " .. self.api_key,
    ["Accept"] = "application/json",
    ["User-Agent"] = self.user_agent,
  }

  local encoded_body = nil
  if opts.body ~= nil then
    local str, enc_err = json.encode(opts.body)
    if not str then
      return nil, make_error("encode_error", "Failed to encode request body as JSON: " .. tostring(enc_err))
    end
    encoded_body = str
    headers["Content-Type"] = "application/json"
  end

  local status, raw_body, resp_headers = self.transport({
    method = method,
    url = url,
    headers = headers,
    body = encoded_body,
    timeout = self.timeout,
  })

  if status == nil then
    return nil, make_error("transport_error", tostring(raw_body or "HTTP transport error"))
  end

  local parsed = nil
  local decode_err = nil
  if type(raw_body) == "string" and trim(raw_body) ~= "" then
    parsed, decode_err = json.decode(raw_body)
  end

  if status < 200 or status >= 300 then
    local msg = extract_error_message(parsed, raw_body, status)
    return nil, make_error("http_error", msg, {
      status = status,
      body = parsed ~= nil and parsed or raw_body,
      raw_body = raw_body,
      headers = resp_headers,
    })
  end

  if status == 204 or raw_body == nil or trim(raw_body) == "" then
    return {}, nil
  end

  if decode_err then
    return nil, make_error("decode_error", "Failed to decode JSON response: " .. tostring(decode_err), {
      status = status,
      raw_body = raw_body,
      headers = resp_headers,
    })
  end

  return parsed, nil
end

function Client:check_auth()
  return self.auth:check()
end

--- Create a new Autotouch API client.
-- @tparam string|table opts API key string or configuration table:
--   - `api_key` (string): Developer API Key (`stk_...`). Falls back to `AUTOTOUCH_API_KEY`.
--   - `base_url` (string, optional): Base API URL (default `"https://app.autotouch.ai/api"`).
--   - `timeout` (number, optional): Request timeout in seconds (default `30`).
--   - `transport` (function, optional): Custom HTTP transport `fn(req) -> status, body, headers`.
-- @treturn table|nil client
-- @treturn table|nil error
function autotouch.new(opts)
  local cfg = {}
  if type(opts) == "string" then
    cfg.api_key = opts
  elseif type(opts) == "table" then
    cfg = opts
  elseif opts ~= nil then
    return nil, validation_error("opts must be an API key string or configuration table.")
  end

  local raw_key = cfg.api_key
  if raw_key == nil and os and os.getenv then
    raw_key = os.getenv("AUTOTOUCH_API_KEY")
  end
  if type(raw_key) ~= "string" or trim(raw_key) == "" then
    return nil, validation_error("api_key is required (pass api_key or set AUTOTOUCH_API_KEY).")
  end

  local raw_base = cfg.base_url or autotouch.DEFAULT_BASE_URL
  if type(raw_base) ~= "string" or trim(raw_base) == "" then
    return nil, validation_error("base_url must be a non-empty string.")
  end
  local base_url = string_gsub(trim(raw_base), "/+$", "")

  local timeout = cfg.timeout or autotouch.DEFAULT_TIMEOUT
  if type(timeout) ~= "number" or timeout <= 0 then
    return nil, validation_error("timeout must be a positive number.")
  end

  local transport = cfg.transport or default_transport
  if type(transport) ~= "function" then
    return nil, validation_error("transport must be a function.")
  end

  local client = setmetatable({
    api_key = trim(raw_key),
    base_url = base_url,
    timeout = timeout,
    transport = transport,
    user_agent = cfg.user_agent or ("autotouch-lua/" .. autotouch._VERSION),
  }, Client)

  client.auth = setmetatable({ _client = client }, Auth)
  client.leads = setmetatable({ _client = client }, Leads)
  client.companies = setmetatable({ _client = client }, Companies)

  return client, nil
end

return autotouch
