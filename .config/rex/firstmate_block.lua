-- Firstmate Native Rex Block Plugin (com.firstmate.deck)
-- 100% pure Lua using Rex 1.1.0 native rex.block_type, rex.tui, rex.exec, and rex.json.

local function env_or(name, fallback)
  local v = os.getenv(name)
  if v and v ~= "" then return v end
  return fallback
end

local function file_exists(path)
  local f = io.open(path, "r")
  if f then f:close(); return true end
  return false
end

local function load_local_config(home)
  local path = home .. "/.config/rex/local.lua"
  if not file_exists(path) then return {} end
  local ok, cfg = pcall(dofile, path)
  if ok and type(cfg) == "table" then return cfg end
  return {}
end

local HOME = env_or("HOME", "")
local LOCAL = load_local_config(HOME)
local FM_HOME = env_or("FM_HOME", LOCAL.fm_home or (HOME .. "/firstmate"))
local STATE_DIR = FM_HOME .. "/state"
local DATA_DIR = FM_HOME .. "/data"
local INBOX_SH = FM_HOME .. "/bin/fm-inbox.sh"
local NEEDS_JSON = STATE_DIR .. "/.deck-needs.json"
local REPOS = (type(LOCAL.repos) == "table") and LOCAL.repos or {}
local IS_LINUX = file_exists("/proc/stat")

local function find_bin(candidates, fallback)
  for _, p in ipairs(candidates) do
    if file_exists(p) then return p end
  end
  return fallback
end

local REX_BIN = find_bin({ "/usr/bin/rex", "/opt/homebrew/bin/rex", "/usr/local/bin/rex" }, "rex")
local REX_OPEN_BIN = find_bin({ "/usr/bin/rex-open", "/opt/homebrew/bin/rex-open", "/usr/local/bin/rex-open" }, IS_LINUX and "xdg-open" or "open")
local FM_COCKPIT_BIN = HOME .. "/.local/bin/fm-cockpit"
local FM_TELEMETRY_BIN = HOME .. "/.local/bin/fm-telemetry"
local FM_WORKER_LOG_BIN = HOME .. "/.local/bin/fm-worker-log"
local FM_DISK_AUDIT_BIN = HOME .. "/.local/bin/fm-disk-audit"
local FM_GALLERY_BIN = HOME .. "/.local/bin/fm-gallery"

local SPARK_BARS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local function make_sparkline(vals)
  if type(vals) ~= "table" or #vals == 0 then return "" end
  local mx = 0
  for _, v in ipairs(vals) do
    local n = tonumber(v) or 0
    if n > mx then mx = n end
  end
  if mx == 0 then return string.rep("▁", #vals) end
  local out = {}
  for _, v in ipairs(vals) do
    local n = tonumber(v) or 0
    local idx = math.max(1, math.min(8, math.floor((n * 7) / mx + 0.5) + 1))
    table.insert(out, SPARK_BARS[idx])
  end
  return table.concat(out)
end

local function fmt_dur_s(secs)
  local s = math.floor(tonumber(secs) or 0)
  if s <= 0 then return "0s" end
  if s < 60 then return tostring(s) .. "s" end
  local m = math.floor(s / 60)
  if m < 60 then return tostring(m) .. "m" end
  local h = math.floor(m / 60)
  local rm = m % 60
  if rm == 0 then return tostring(h) .. "h" end
  return string.format("%dh%02dm", h, rm)
end

-- Palette
local S_TEXT       = rex.tui.style{ fg = "#e6edf3" }
local S_BOLD       = rex.tui.style{ fg = "#e6edf3", bold = true }
local S_MUTED      = rex.tui.style{ fg = "#8b949e" }
local S_DIM        = rex.tui.style{ fg = "#484f58" }
local S_BORDER     = rex.tui.style{ fg = "#30363d" }
local S_BORDER_ACT = rex.tui.style{ fg = "#58a6ff" }
local S_BORDER_WRN = rex.tui.style{ fg = "#d29922" }
local S_ACCENT     = rex.tui.style{ fg = "#58a6ff", bold = true }
local S_GREEN      = rex.tui.style{ fg = "#3fb950", bold = true }
local S_AMBER      = rex.tui.style{ fg = "#d29922", bold = true }
local S_SEL_BG     = rex.tui.style{ fg = "#e6edf3", bg = "#1f293d", bold = true }
local S_SEL_MUTED  = rex.tui.style{ fg = "#8b949e", bg = "#1f293d" }
local S_TAB_IDLE   = rex.tui.style{ fg = "#8b949e", bg = "#21262d" }
local S_TAB_WARN   = rex.tui.style{ fg = "#d29922", bg = "#21262d", bold = true }
local S_TAB_ACT    = rex.tui.style{ fg = "#ffffff", bg = "#1f6feb", bold = true }
local S_TAB_ACT_W  = rex.tui.style{ fg = "#000000", bg = "#d29922", bold = true }
local S_KEY        = rex.tui.style{ fg = "#e6edf3", bg = "#21262d", bold = true }
local S_BTN_OK     = rex.tui.style{ fg = "#000000", bg = "#3fb950", bold = true }
local S_BTN_ACT    = rex.tui.style{ fg = "#ffffff", bg = "#1f6feb", bold = true }

local TABS = { "Needs You", "Fleet", "In Review" }

local function run_capture(cmd)
  local res = rex.exec(cmd)
  if type(res) == "table" then
    local out = res.stdout or res.out or ""
    if res.code and res.code ~= 0 and out == "" then
      return nil, tostring(res.stderr or ("exit " .. tostring(res.code)))
    end
    return out, nil
  end
  return tostring(res or ""), nil
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function title_case(s)
  s = tostring(s or "")
  return (s:gsub("^%l", string.upper))
end

local function disk_free_gb()
  local out = run_capture({ "df", "-BG", "--output=avail", FM_HOME })
  if not out then return 0 end
  local n = out:match("\n%s*(%d+)G")
  return tonumber(n) or 0
end

local function parse_meta(path)
  local meta = {}
  local raw = read_file(path)
  if not raw then return meta end
  for line in raw:gmatch("[^\r\n]+") do
    local k, v = line:match("^([^=]+)=(.*)$")
    if k then meta[trim(k)] = trim(v) end
  end
  return meta
end

local function last_status_line(tid)
  local raw = read_file(STATE_DIR .. "/" .. tid .. ".status")
  if not raw then return "" end
  local last = ""
  for line in raw:gmatch("[^\r\n]+") do
    local s = trim(line)
    if s ~= "" then last = s end
  end
  return last
end

local function load_cockpit_snapshot()
  if not file_exists(FM_COCKPIT_BIN) then return nil end
  local out = run_capture({ FM_COCKPIT_BIN, "--home", FM_HOME })
  if not out or out == "" then return nil end
  local ok, data = pcall(rex.json.decode, out)
  if not ok or type(data) ~= "table" then return nil end
  return data
end

local function classify_worker_state(parked, status)
  if parked == "1" or status:find("parked on review", 1, true) then
    return "parked"
  elseif status:match("^done") then
    return "done"
  elseif status:match("^blocked") then
    return "blocked"
  elseif status:match("^needs%-decision") then
    return "decision"
  elseif status:match("^paused") then
    return "paused"
  end
  return "live"
end

local function load_fleet_and_needs()
  local fleet = {}
  local tracked_urls = {}
  local seen = {}

  local snap = load_cockpit_snapshot()
  if snap and type(snap.workers) == "table" then
    for _, w in ipairs(snap.workers) do
      local tid = tostring(w.id or "")
      if tid ~= "" then
        local pr = tostring(w.pr or "")
        if pr ~= "" then
          tracked_urls[(pr:gsub("/+$", ""))] = true
        end
        local status = tostring(w.status or "")
        local st = classify_worker_state(tostring(w.parked or ""), status)
        local model = (w.model and w.model ~= "") and tostring(w.model)
          or ((w.harness and w.harness ~= "") and tostring(w.harness) or "-")
        if w.effort and w.effort ~= "" then model = model .. "/" .. tostring(w.effort) end
        seen[tid] = true
        table.insert(fleet, {
          kind = "worker",
          id = tid,
          role = (w.kind and w.kind ~= "") and tostring(w.kind) or "ship",
          model = model,
          state = st,
          pr = pr,
          block_id = tostring(w.rex_block_id or ""),
          window_id = tostring(w.rex_window_id or ""),
          session_id = tostring(w.rex_session_id or ""),
          status = (status:gsub("%[at=%d+%]%s*", "")),
        })
      end
    end
  else
    local ls_out = run_capture({ "/bin/sh", "-c", "ls -1 '" .. STATE_DIR .. "'/*.meta 2>/dev/null" })
    if ls_out then
      for mf in ls_out:gmatch("[^\r\n]+") do
        local tid = mf:match("([^/]+)%.meta$")
        if tid then
          local m = parse_meta(mf)
          if m.pr and m.pr ~= "" then
            tracked_urls[(m.pr:gsub("/+$", ""))] = true
          end
          local status = last_status_line(tid)
          local st = classify_worker_state(m.parked or "", status)
          local model = m.model or m.harness or "-"
          if m.effort and m.effort ~= "" then model = model .. "/" .. m.effort end
          seen[tid] = true
          table.insert(fleet, {
            kind = "worker",
            id = tid,
            role = m.kind or "ship",
            model = model,
            state = st,
            pr = m.pr or "",
            block_id = m.rex_block_id or "",
            window_id = m.rex_window_id or "",
            session_id = m.rex_session_id or "",
            status = (status:gsub("%[at=%d+%]%s*", "")),
          })
        end
      end
    end
  end

  local needs = {}
  local seen_needs = {}
  -- Needs You shows only captain-facing items (backlog captain holds + state/.deck-needs.json),
  -- never raw internal worker-to-Firstmate needs-decision/ask-user status lines.

  if snap and type(snap.backlog) == "table" then
    for _, b in ipairs(snap.backlog) do
      local tid = tostring(b.id or "")
      local section = tostring(b.section or "")
      local rest = tostring(b.rest or "")
      if tid ~= "" then
        if (section == "in flight" or section == "queued" or section == "held") and not seen[tid] then
          seen[tid] = true
          table.insert(fleet, {
            kind = "backlog",
            id = tid,
            role = section,
            model = "-",
            state = section,
            pr = "",
            block_id = "",
            status = rest,
          })
        end
        if b.is_hold == true and not seen_needs[tid] then
          seen_needs[tid] = true
          local url = rest:match("(https://%S+)") or ""
          url = url:gsub("[%)%.,%]]+$", "")
          table.insert(needs, {
            kind = "HOLD",
            id = tid,
            summary = rest,
            block_id = "",
            url = url,
          })
        end
      end
    end
  else
    local backlog = read_file(DATA_DIR .. "/backlog.md")
    if backlog then
      local section = ""
      for line in backlog:gmatch("[^\r\n]+") do
        local s = trim(line)
        if s:match("^##%s+") then
          section = string.lower(trim(s:sub(4)))
        else
          local tid, rest = s:match("^%-%s+%[.% ]%s+`([^`]+)`%s*(.*)$")
          if tid then
            if (section == "in flight" or section == "queued" or section == "held") and not seen[tid] then
              seen[tid] = true
              table.insert(fleet, {
                kind = "backlog",
                id = tid,
                role = section,
                model = "-",
                state = section,
                pr = "",
                block_id = "",
                status = trim(rest),
              })
            end
            local low = string.lower(s)
            if (section == "held" or low:find("(hold:", 1, true) or low:find("captain hold", 1, true)) and not seen_needs[tid] then
              seen_needs[tid] = true
              local url = rest:match("(https://%S+)") or ""
              url = url:gsub("[%)%.,%]]+$", "")
              table.insert(needs, {
                kind = "HOLD",
                id = tid,
                summary = trim(rest),
                block_id = "",
                url = url,
              })
            end
          end
        end
      end
    end
  end

  local raw_needs = read_file(NEEDS_JSON)
  if raw_needs and raw_needs ~= "" then
    local ok, arr = pcall(rex.json.decode, raw_needs)
    if ok and type(arr) == "table" then
      for _, e in ipairs(arr) do
        local eid = tostring(e.id or "item")
        if not seen_needs[eid] then
          seen_needs[eid] = true
          local det = nil
          if type(e.details) == "table" then
            local parts = {}
            for _, ln in ipairs(e.details) do table.insert(parts, tostring(ln)) end
            det = table.concat(parts, "\n")
          elseif type(e.details) == "string" and e.details ~= "" then
            det = e.details
          end
          table.insert(needs, {
            kind = string.upper(tostring(e.kind or "DECISION")),
            id = eid,
            summary = tostring(e.summary or ""),
            details = det,
            block_id = tostring(e.block_id or ""),
            url = tostring(e.url or ""),
            options = (type(e.options) == "table" and #e.options > 0) and e.options or nil,
            images = (type(e.images) == "table" and #e.images > 0) and e.images or nil,
          })
        end
      end
    end
  end

  return fleet, needs, tracked_urls
end

local function resets_in(iso)
  if not iso or iso == "" then return "" end
  local ok, ts = pcall(rex.time.parse, iso)
  if not ok or type(ts) ~= "number" then return "" end
  local now = rex.time.now()
  local h = (ts - now) / 3600
  if h <= 0 then return "soon" end
  if h >= 24 then return string.format("%.1fd", h / 24) end
  return string.format("%.1fh", h)
end

local function read_env_var(path, key)
  local raw = read_file(path)
  if not raw then return "" end
  for line in raw:gmatch("[^\r\n]+") do
    local s = line:gsub("^%s*export%s+", "")
    local k, v = s:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k == key then
      return (v:gsub('^["\']', ""):gsub('["\']$', ""))
    end
  end
  return ""
end

local _fw_account_cache = nil

local function load_fireworks_spend()
  local fw_key = read_env_var(FM_HOME .. "/.env", "FIREWORKS_API_KEY")
  if fw_key == "" then fw_key = read_env_var(HOME .. "/.env.zsh", "FIREWORKS_API_KEY") end
  if fw_key == "" then fw_key = read_env_var(HOME .. "/.zshrc", "FIREWORKS_API_KEY") end
  if fw_key == "" then fw_key = read_env_var(HOME .. "/.bashrc", "FIREWORKS_API_KEY") end
  if fw_key == "" then return nil end

  local acct = _fw_account_cache
  if not acct or acct == "" then
    local out = run_capture({
      "curl", "-sfS", "--max-time", "8",
      "-H", "Authorization: Bearer " .. fw_key,
      "https://api.fireworks.ai/v1/accounts"
    })
    if not out or out == "" then return nil end
    local ok, data = pcall(rex.json.decode, out)
    if ok and type(data) == "table" and type(data.accounts) == "table" and data.accounts[1] and data.accounts[1].name then
      acct = tostring(data.accounts[1].name):gsub("^accounts/", "")
      _fw_account_cache = acct
    end
  end
  if not acct or acct == "" then return nil end

  local start_t = os.date("!%Y-%m-01T00:00:00Z")
  local end_t = os.date("!%Y-%m-%dT00:00:00Z", os.time() + 86400)
  local url = "https://api.fireworks.ai/v1/accounts/" .. acct
    .. "/billing/summary?startTime=" .. start_t .. "&endTime=" .. end_t .. "&granularity=DAILY"
  local out = run_capture({
    "curl", "-sfS", "--max-time", "10",
    "-H", "Authorization: Bearer " .. fw_key,
    url
  })
  if not out or out == "" then return nil end
  local ok, data = pcall(rex.json.decode, out)
  if not ok or type(data) ~= "table" then return nil end
  local total = 0.0
  for _, item in ipairs(data.lineItems or {}) do
    local tc = item.totalCost
    if type(tc) == "table" then
      local u = tonumber(tc.units) or 0
      local n = tonumber(tc.nanos) or 0
      total = total + u + (n / 1e9)
    end
  end
  return { kind = "usd", label = "Fireworks", value = total, limit = 0, extra = "mtd" }
end

local function load_quota()
  local or_key = read_env_var(FM_HOME .. "/.env", "OPENROUTER_API_KEY")
  if or_key == "" then or_key = read_env_var(HOME .. "/.env.zsh", "OPENROUTER_API_KEY") end
  if or_key == "" then or_key = read_env_var(HOME .. "/.zshrc", "OPENROUTER_API_KEY") end
  if or_key == "" then or_key = read_env_var(HOME .. "/.bashrc", "OPENROUTER_API_KEY") end
  local env_str = "NVM_BIN=\"$(ls -d '" .. HOME .. "/.nvm/versions/node'/*/bin 2>/dev/null | sort -V | tail -1)\"; "
    .. "unset QUOTA_AXI_CLAUDE_PROFILES; export HOME='" .. HOME .. "' PATH=\"${NVM_BIN:+$NVM_BIN:}/opt/homebrew/bin:/usr/local/bin:" .. HOME .. "/.local/bin:/usr/bin:/bin\""
  if type(LOCAL.claude_profiles) == "table" and #LOCAL.claude_profiles > 0 then
    env_str = env_str .. " QUOTA_AXI_CLAUDE_PROFILES='" .. table.concat(LOCAL.claude_profiles, ":"):gsub("'", "'\\''") .. "'"
  end
  if or_key ~= "" then
    env_str = env_str .. " OPENROUTER_API_KEY='" .. or_key:gsub("'", "'\\''") .. "'"
  end
  local out = run_capture({
    "/bin/bash", "-c",
    env_str .. "; quota-axi --json --provider claude,codex,agy,opencode-go,openrouter 2>/dev/null"
  })
  if not out or out == "" then return nil end
  local ok, data = pcall(rex.json.decode, out)
  if not ok or type(data) ~= "table" then return nil end
  local items = {}
  for _, p in ipairs(data.providers or {}) do
    if not p.notSetUp then
      local name = tostring(p.provider or "?")
      local plan = p.plan
      local windows = {}
      for _, w in ipairs(p.windows or {}) do
        if w.id then windows[w.id] = w end
      end
      local lbl
      if name == "claude" and plan and plan ~= "" then
        lbl = "Claude " .. title_case(plan)
      elseif name == "agy" then
        lbl = "AGY"
      elseif name == "opencode-go" then
        lbl = "OC Go"
      elseif name == "openrouter" then
        lbl = "OpenRouter"
      else
        lbl = title_case(name)
      end

      local avail = (p.quotaSemantics and p.quotaSemantics.effectiveAvailability) or {}
      local chosen = nil
      for _, a in ipairs(avail) do
        if a.effectivePercentRemaining ~= nil then
          chosen = a
          break
        end
      end
      if chosen then
        local pct = chosen.effectivePercentRemaining
        local limiting = chosen.limitingWindowIds or chosen.boundedBy or {}
        local reset_at = nil
        for _, wid in ipairs(limiting) do
          if windows[wid] and windows[wid].resetsAt then
            reset_at = windows[wid].resetsAt
            break
          end
        end
        table.insert(items, { kind = "pct", label = lbl, value = pct, extra = resets_in(reset_at) })
      elseif p.credits and p.credits.remaining ~= nil then
        local cap, limit_n = "", 0
        for _, w in ipairs(p.windows or {}) do
          if w.limitUsd ~= nil then cap = string.format("/$%g", w.limitUsd); limit_n = w.limitUsd; break end
        end
        table.insert(items, { kind = "usd", label = lbl, value = p.credits.remaining, limit = limit_n, extra = cap ~= "" and cap or "usd" })
      else
        local added = false
        for _, w in ipairs(p.windows or {}) do
          if w.remainingUsd ~= nil then
            table.insert(items, { kind = "usd", label = lbl, value = w.remainingUsd, limit = 0, extra = "usd" })
            added = true
            break
          elseif w.limitUsd ~= nil and w.spentUsd ~= nil then
            table.insert(items, { kind = "usd", label = lbl, value = w.limitUsd - w.spentUsd, limit = w.limitUsd, extra = string.format("/$%g", w.limitUsd) })
            added = true
            break
          elseif w.percentRemaining ~= nil then
            table.insert(items, { kind = "pct", label = lbl, value = w.percentRemaining, extra = resets_in(w.resetsAt) })
            added = true
            break
          end
        end
        if not added then
          table.insert(items, { kind = "unknown", label = lbl, value = 0, extra = "pending" })
        end
      end
    end
  end
  local fw_item = load_fireworks_spend()
  if fw_item then
    table.insert(items, fw_item)
  end
  return items
end

local function load_worker_prs(tracked_urls)
  local prs = {}
  for _, repo in ipairs(REPOS) do
    local short = repo:match("([^/]+)$") or repo
    local out = run_capture({
      "gh", "pr", "list", "-R", repo, "--state", "open", "--author", "@me", "--limit", "30",
      "--json", "number,title,headRefName,isDraft,reviewDecision,url,statusCheckRollup"
    })
    if out and out ~= "" then
      local ok, arr = pcall(rex.json.decode, out)
      if ok and type(arr) == "table" then
        for _, item in ipairs(arr) do
          local branch = tostring(item.headRefName or "")
          local url = tostring(item.url or ""):gsub("/+$", "")
          if branch:match("^fm/") or tracked_urls[url] then
            local ci = "-"
            local checks = item.statusCheckRollup or {}
            if #checks > 0 then
              local has_fail, has_run = false, false
              for _, c in ipairs(checks) do
                local conc = string.upper(tostring(c.conclusion or c.state or ""))
                local st = string.upper(tostring(c.status or ""))
                if conc == "FAILURE" or conc == "ERROR" or conc == "TIMED_OUT" or conc == "CANCELLED" then
                  has_fail = true
                elseif st == "IN_PROGRESS" or st == "QUEUED" or st == "PENDING" or conc == "PENDING" or conc == "EXPECTED" then
                  has_run = true
                end
              end
              ci = has_fail and "FAIL" or (has_run and "RUN" or "PASS")
            end
            table.insert(prs, {
              repo = short,
              full_repo = repo,
              number = item.number,
              branch = branch,
              draft = item.isDraft == true,
              decision = (item.reviewDecision and item.reviewDecision ~= "") and item.reviewDecision or "IN REVIEW",
              ci = ci,
              title = tostring(item.title or ""),
              url = tostring(item.url or ""),
            })
          end
        end
      end
    end
  end
  return prs
end

local function load_snapshot(blk, full)
  local fleet, needs, tracked_urls = load_fleet_and_needs()
  blk.cache.fleet = fleet
  blk.cache.needs = needs
  blk.cache.disk = disk_free_gb()
  if full then
    local q = load_quota()
    if q then blk.cache.quota = q end
    blk.cache.prs = load_worker_prs(tracked_urls)
    blk.cache.full_loaded = true
  end
  if #needs == 0 then
    blk.state.drawer = false
  end
  blk:set_title(#needs > 0 and ("Firstmate (" .. tostring(#needs) .. ")") or "Firstmate")
  blk:redraw()
end

local function remove_deck_need(id)
  local raw = read_file(NEEDS_JSON)
  if not raw then return false end
  local ok, arr = pcall(rex.json.decode, raw)
  if not ok or type(arr) ~= "table" then return false end
  local kept = rex.json.array()
  local removed = false
  for _, e in ipairs(arr) do
    if tostring(e.id or "") == tostring(id) then
      removed = true
    else
      table.insert(kept, e)
    end
  end
  if not removed then return false end
  local wf = io.open(NEEDS_JSON, "w")
  if not wf then return false end
  wf:write(rex.json.encode(kept))
  wf:close()
  return true
end

local function set_msg(blk, text)
  blk.cache.msg = text
  blk.cache.msg_until = rex.time.monotonic() + 4
  blk:redraw()
end

local function active_items(blk)
  local t = blk.state.tab or 1
  if t == 1 then return blk.cache.needs or {} end
  if t == 2 then return blk.cache.fleet or {} end
  return blk.cache.prs or {}
end

local function trunc(s, maxw)
  s = tostring(s or "")
  s = s:gsub("\\r\\n", " "):gsub("\\n", " "):gsub("\\t", " "):gsub("[\r\n\t]+", " ")
  if maxw <= 1 then return "" end
  return rex.text.truncate(s, maxw, "…")
end

local function pad_right(s, w)
  return rex.text.pad(trunc(s, w), w, "left")
end

local function pad_left(s, w)
  return rex.text.pad(trunc(s, w), w, "right")
end

local function draw_box(frame, x, y, w, h, border_style, title, title_style, subtitle)
  if w < 4 or h < 2 then return end
  local inner = w - 2
  local top_mid = string.rep("─", inner)
  if title and #title > 0 then
    local t_txt = " " .. title .. " "
    local rem = math.max(0, inner - rex.text.width(t_txt) - 1)
    frame:print(x, y, border_style("╭─"), (title_style or S_BOLD)(t_txt), border_style(string.rep("─", rem) .. "╮"))
  else
    frame:print(x, y, border_style("╭" .. top_mid .. "╮"))
  end
  for row = y + 1, y + h - 2 do
    frame:print(x, row, border_style("│"))
    frame:print(x + w - 1, row, border_style("│"))
  end
  if subtitle and #subtitle > 0 then
    local s_txt = " " .. subtitle .. " "
    local rem = math.max(0, inner - rex.text.width(s_txt) - 1)
    frame:print(x, y + h - 1, border_style("╰" .. string.rep("─", rem)), S_MUTED(s_txt), border_style("─╯"))
  else
    frame:print(x, y + h - 1, border_style("╰" .. top_mid .. "╯"))
  end
end

local function badge_span(st, sel, col_w)
  local s = string.lower(tostring(st or ""))
  local bg = sel and "#1f293d" or nil
  local function mk(fg, lbl)
    local txt = col_w and pad_right(lbl, col_w) or lbl
    return rex.tui.style{ fg = fg, bg = bg, bold = true }(txt)
  end
  if s == "live" or s == "approved" then return mk("#3fb950", "● " .. string.upper(s)) end
  if s == "in flight" then return mk("#58a6ff", "◌ IN FLIGHT") end
  if s == "changes_requested" then return mk("#f85149", "▲ CHANGES") end
  if s == "decision" or s == "blocked" or s == "approve" then return mk("#f85149", "▲ " .. string.upper(s)) end
  if s == "parked" or s == "paused" or s == "in review" or s == "review" or s == "queued" or s == "hold" then return mk("#d29922", "◐ " .. string.upper(s)) end
  return mk("#8b949e", "• " .. string.upper(s))
end

local bt = rex.block_type{
  name = "com.firstmate.deck",
  title = "Firstmate",
  description = "Native Firstmate Fleet Deck (Quota, Needs You, Fleet, In Review)",

  create = function(blk)
    blk.state.tab = blk.state.tab or 1
    blk.state.cursor = blk.state.cursor or 1
    blk.state.drawer = false
    blk.cache.needs = {}
    blk.cache.fleet = {}
    blk.cache.prs = {}
    blk.cache.quota = {}
    blk.cache.disk = 0
    blk.cache.full_loaded = false
    blk.cache.chat_block = (blk.options and blk.options.chat_block) or ""
    blk:set_title("Firstmate")

    blk:after(0.05, function()
      load_snapshot(blk, false)
      if #blk.cache.needs == 0 and blk.state.tab == 1 then
        blk.state.tab = 2
        blk:redraw()
      end
      load_snapshot(blk, true)
    end)
    blk:every(3, function() load_snapshot(blk, false) end)
    blk:every(30, function() load_snapshot(blk, true) end)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 30 or h < 12 then
      frame:print(1, 1, S_MUTED("Resize pane larger"))
      return
    end

    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then
      blk.cache.msg = nil
    end

    -- 1. Top Quota Card (1-based coordinates: top-left is 1,1; bottom-right is w,h)
    local qh = 9
    local disk_str = string.format("Disk %.0fG free", blk.cache.disk or 0)
    draw_box(frame, 1, 1, w, qh, S_BORDER, "Quota", S_BOLD, disk_str)

    local quota = blk.cache.quota or {}
    if #quota == 0 then
      frame:print(3, 2, S_MUTED(trunc("Loading quota…", w - 4)))
    else
      local bar_w = math.max(4, w - 40)
      for i = 1, math.min(6, #quota) do
        local q = quota[i]
        local row = i + 1
        local lbl = pad_right(q.label or "?", 12)
        if q.kind == "pct" then
          local pct = math.max(0, math.min(100, math.floor((q.value or 0) + 0.5)))
          local filled = math.floor(pct / 100 * bar_w + 0.5)
          local col = pct >= 40 and "#3fb950" or (pct >= 20 and "#d29922" or "#f85149")
          local st_bar = rex.tui.style{ fg = col }
          local st_pct = rex.tui.style{ fg = col, bold = true }
          local rst = (q.extra and q.extra ~= "") and ("↻ " .. q.extra) or ""
          frame:print(
            3, row,
            S_TEXT(lbl), " ",
            st_bar(string.rep("━", filled)),
            S_DIM(string.rep("━", math.max(0, bar_w - filled))), " ",
            st_pct(pad_left(tostring(pct) .. "%", 6)), " ",
            S_MUTED(pad_left(rst, 9))
          )
        elseif q.kind == "usd" then
          local usd = string.format("$%.2f", q.value or 0)
          frame:print(
            3, row,
            S_TEXT(lbl), " ",
            S_DIM(string.rep("━", bar_w)), " ",
            S_GREEN(pad_left(usd, 6)), " ",
            S_MUTED(pad_left(q.extra or "", 9))
          )
        else
          frame:print(
            3, row,
            S_TEXT(lbl), " ",
            S_DIM(string.rep("━", bar_w)), " ",
            S_MUTED(pad_left("?", 6)), " ",
            S_MUTED(pad_left(q.extra or "", 9))
          )
        end
        frame:print(w - 1, row, S_TEXT(" "), S_BORDER("│"))
      end
    end

    -- 2. Pill Tab Bar
    local tab_y = qh + 1
    local needs_n = #(blk.cache.needs or {})
    local counts = { needs_n, #(blk.cache.fleet or {}), #(blk.cache.prs or {}) }
    local cur_x = 2
    local tab = blk.state.tab or 1
    for i = 1, 3 do
      local pill = string.format(" %d %s (%d) ", i, TABS[i], counts[i])
      local st
      if i == tab then
        st = (i == 1 and needs_n > 0) and S_TAB_ACT_W or S_TAB_ACT
      else
        st = (i == 1 and needs_n > 0) and S_TAB_WARN or S_TAB_IDLE
      end
      if cur_x + rex.text.width(pill) <= w then
        frame:print(cur_x, tab_y, st(pill))
      end
      cur_x = cur_x + rex.text.width(pill) + 1
    end

    -- 3. Main Card (full height — Enter on Needs You opens a centered floating modal)
    local items = active_items(blk)
    local n = #items
    local cursor = math.max(1, math.min(blk.state.cursor or 1, math.max(1, n)))
    blk.state.cursor = cursor

    local main_y = tab_y + 1
    local main_h = math.max(4, h - main_y)
    local main_border = (tab == 1 and needs_n > 0) and S_BORDER_WRN or S_BORDER_ACT
    local main_title_st = (tab == 1 and needs_n > 0) and S_AMBER or S_ACCENT
    draw_box(frame, 1, main_y, w, main_h, main_border, TABS[tab], main_title_st, tostring(n) .. " item(s)")

    local hdr_y = main_y + 1
    local inner_w = math.max(10, w - 4)
    if tab == 1 then
      frame:print(3, hdr_y, S_MUTED(trunc(pad_right("Type", 11) .. " " .. pad_right("Task", 18) .. " " .. "What's needed", inner_w)))
    elseif tab == 2 then
      frame:print(3, hdr_y, S_MUTED(trunc(pad_right("Status", 11) .. " " .. pad_right("Task", 20) .. " " .. pad_right("Model", 11) .. " " .. "Detail", inner_w)))
    else
      frame:print(3, hdr_y, S_MUTED(trunc(pad_right("Repo", 8) .. " " .. pad_right("PR", 6) .. " " .. pad_right("CI", 6) .. " " .. pad_right("Review", 11) .. " " .. "Title", inner_w)))
    end

    local max_rows = math.max(1, main_h - 3)
    if n == 0 then
      local empty = tab == 1 and "All clear — nothing needs your input right now."
        or (tab == 2 and "No active or queued workers."
        or (blk.cache.full_loaded and "No worker PRs currently in review." or "Loading worker PRs…"))
      frame:print(3, hdr_y + 1, S_MUTED(trunc(empty, inner_w)))
    else
      local offset = cursor > max_rows and (cursor - max_rows) or 0
      for r = 1, math.min(max_rows, n - offset) do
        local idx = offset + r
        local it = items[idx]
        local ry = hdr_y + r
        local sel = (idx == cursor)
        local st_t = sel and S_SEL_BG or S_TEXT
        local st_m = sel and S_SEL_MUTED or S_MUTED
        if sel then
          frame:print(2, ry, S_SEL_BG(string.rep(" ", w - 2)))
        end
        if tab == 1 then
          local rem_w = math.max(4, inner_w - 31)
          frame:print(
            3, ry,
            badge_span(it.kind, sel, 11), st_t(" "),
            st_t(pad_right(it.id, 18)), st_t(" "),
            st_t(trunc(it.summary, rem_w))
          )
        elseif tab == 2 then
          local rem_w = math.max(4, inner_w - 45)
          frame:print(
            3, ry,
            badge_span(it.state, sel, 11), st_t(" "),
            st_t(pad_right(it.id, 20)), st_t(" "),
            st_m(pad_right(it.model, 11)), st_t(" "),
            st_m(trunc(it.status, rem_w))
          )
        else
          local ci = it.ci or "-"
          local bg = sel and "#1f293d" or nil
          local ci_sp = ci == "PASS" and rex.tui.style{ fg = "#3fb950", bg = bg, bold = true }("✓ OK  ")
            or (ci == "FAIL" and rex.tui.style{ fg = "#f85149", bg = bg, bold = true }("✕ FAIL")
            or (ci == "RUN" and rex.tui.style{ fg = "#58a6ff", bg = bg, bold = true }("◌ RUN ")
            or st_m("-     ")))
          local rev_st = it.draft and "draft" or (it.decision or "in review")
          local rem_w = math.max(4, inner_w - 35)
          frame:print(
            3, ry,
            rex.tui.style{ fg = "#58a6ff", bg = bg }(pad_right(it.repo, 8)), st_t(" "),
            st_t(pad_right("#" .. tostring(it.number), 6)), st_t(" "),
            ci_sp, st_t(" "),
            badge_span(rev_st, sel, 11), st_t(" "),
            st_t(trunc(it.title, rem_w))
          )
        end
        frame:print(w - 1, ry, st_t(" "), main_border("│"))
      end
    end

    -- 5. Footer Controls pinned to bottom row (y = h)
    local fy = h
    if blk.cache.msg then
      frame:print(2, fy, S_ACCENT("▸ "), S_BOLD(trunc(blk.cache.msg, w - 4)))
    else
      local hints = tab == 1
        and { { "1-3/Tab", "tabs" }, { "j/k", "move" }, { "Enter", "modal" }, { "o", "open" }, { "a", "approve" }, { "f", "focus" }, { "x", "dismiss" } }
        or (tab == 3
          and { { "1-3/Tab", "tabs" }, { "j/k", "move" }, { "Enter", "open PR" }, { "r", "refresh" }, { "q", "close" } }
          or { { "1-3/Tab", "tabs" }, { "j/k", "move" }, { "Enter", "focus" }, { "r", "refresh" }, { "q", "close" } })
      local fx = 2
      for _, hpair in ipairs(hints) do
        local k_txt = " " .. hpair[1] .. " "
        local l_txt = " " .. hpair[2] .. " "
        if fx + rex.text.width(k_txt) + rex.text.width(l_txt) <= w then
          frame:print(fx, fy, S_KEY(k_txt), S_MUTED(l_txt))
        end
        fx = fx + rex.text.width(k_txt) + rex.text.width(l_txt)
      end
    end
  end,
}

local function pick_option(blk, idx)
  local items = active_items(blk)
  local it = items[blk.state.cursor or 1]
  if not it or type(it.options) ~= "table" or not it.options[idx] then return false end
  local choice = tostring(it.options[idx])
  local note = string.format("[deck-choice] %s: option %d (%s)", tostring(it.id), idx, choice)
  local _, err = run_capture({ INBOX_SH, "note", "--", note })
  remove_deck_need(it.id)
  blk.state.drawer = false
  load_snapshot(blk, false)
  if err then
    set_msg(blk, "Inbox error: " .. tostring(err))
  else
    set_msg(blk, "✓ Picked #" .. tostring(idx) .. " (" .. trunc(choice, 28) .. ") — notified Firstmate")
  end
  return true
end

-- Keybindings
for n = 1, 9 do
  local k = tostring(n)
  bt.keys[k] = function(blk)
    if blk.state.drawer and blk.state.tab == 1 then
      if pick_option(blk, n) then return end
    end
    if n <= 3 then
      blk.state.tab = n
      blk.state.cursor = 1
      blk.state.drawer = false
      blk:redraw()
    end
  end
end
bt.keys["tab"] = function(blk) blk.state.tab = ((blk.state.tab or 1) % 3) + 1; blk.state.cursor = 1; blk.state.drawer = false; blk:redraw() end

local function move(blk, delta)
  local items = active_items(blk)
  if #items == 0 then return end
  blk.state.cursor = math.max(1, math.min(#items, (blk.state.cursor or 1) + delta))
  blk:redraw()
end
bt.keys["j"] = function(blk) move(blk, 1) end
bt.keys["down"] = function(blk) move(blk, 1) end
bt.keys["k"] = function(blk) move(blk, -1) end
bt.keys["up"] = function(blk) move(blk, -1) end

bt.keys["r"] = function(blk)
  set_msg(blk, "Refreshing…")
  blk:after(0.01, function() load_snapshot(blk, true) end)
end

bt.keys["escape"] = function(blk)
  if blk.state.drawer then
    blk.state.drawer = false
    blk:redraw()
  end
end

bt.keys["q"] = function(blk) blk:close() end

local function open_url(url)
  if not url or url == "" then return nil, "no URL" end
  return run_capture({ REX_OPEN_BIN, url })
end

local function open_visuals(it)
  if not it or type(it.images) ~= "table" or #it.images == 0 then return nil, "no visuals" end
  if file_exists(FM_GALLERY_BIN) then
    local cmd = {
      FM_GALLERY_BIN,
      "--id", tostring(it.id or "visual"),
      "--title", tostring(it.id or "Visuals"),
      "--summary", tostring(it.summary or ""),
      "--url", tostring(it.url or ""),
      "--out-dir", "/tmp/firstmate-visuals",
    }
    for i, item in ipairs(it.images) do
      local lbl, p
      if type(item) == "table" then
        lbl = tostring(item.label or ("Image " .. tostring(i)))
        p = tostring(item.path or "")
      else
        p = tostring(item)
        lbl = p:match("([^/]+)$") or p
      end
      if p:sub(1, 2) == "~/" then p = HOME .. p:sub(2) end
      table.insert(cmd, "--image")
      table.insert(cmd, lbl)
      table.insert(cmd, p)
    end
    local out_name, gerr = run_capture(cmd)
    out_name = trim(out_name or "")
    if not gerr and out_name ~= "" then
      local srv_py = [[
import socket, subprocess, sys, time
port, vdir, rex_bin = 19471, '/tmp/firstmate-visuals', sys.argv[1]
def up():
    try:
        with socket.create_connection(('127.0.0.1', port), timeout=0.15):
            return True
    except OSError:
        return False
if not up():
    srv = r'''
import http.server, os, subprocess, sys, time
port, vdir, rex_bin = int(sys.argv[1]), sys.argv[2], sys.argv[3]
os.chdir(vdir)
last_hit = [time.monotonic()]
class H(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        last_hit[0] = time.monotonic()
        super().do_GET()
    def log_message(self, *args):
        pass
httpd = http.server.ThreadingHTTPServer(('127.0.0.1', port), H)
httpd.timeout = 5
while time.monotonic() - last_hit[0] < 300:
    httpd.handle_request()
httpd.server_close()
'''
    subprocess.Popen([sys.executable, '-c', srv, str(port), vdir, rex_bin],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        start_new_session=True, close_fds=True)
    for _ in range(20):
        if up(): break
        time.sleep(0.05)
]]
      run_capture({ "python3", "-c", srv_py, REX_BIN })
      return run_capture({ REX_OPEN_BIN, "http://127.0.0.1:19471/" .. out_name })
    end
  end
  local spec = rex.json.encode({
    id = tostring(it.id or "visual"),
    title = tostring(it.id or "Visuals"),
    summary = tostring(it.summary or ""),
    url = tostring(it.url or ""),
    images = it.images,
  })
  local py = [==[
import base64, html, json, os, pathlib, re, socket, subprocess, sys, time
spec = json.loads(sys.argv[1])
safe_id = re.sub(r'[^a-zA-Z0-9._-]+', '-', spec.get('id', 'visual'))
vdir = pathlib.Path('/tmp/firstmate-visuals')
vdir.mkdir(parents=True, exist_ok=True)
out = vdir / f'firstmate-visual-{safe_id}.html'
cards = []
for i, item in enumerate(spec.get('images', []), 1):
    if isinstance(item, dict):
        label = str(item.get('label') or f'Image {i}')
        path = str(item.get('path') or '')
    else:
        path = str(item)
        label = pathlib.Path(path).name
    p = pathlib.Path(os.path.expanduser(path))
    if not p.is_file():
        cards.append(f'<div class="card"><div class="cap">{html.escape(label)}</div><div class="miss">Missing: {html.escape(path)}</div></div>')
        continue
    ext = p.suffix.lower().lstrip('.') or 'png'
    mime = 'image/jpeg' if ext in ('jpg', 'jpeg') else f'image/{ext}'
    b64 = base64.b64encode(p.read_bytes()).decode('ascii')
    cards.append(f'<figure class="card"><figcaption class="cap">{html.escape(label)}</figcaption><img src="data:{mime};base64,{b64}" onclick="zoom(this)"/></figure>')
link = spec.get('url', '')
link_html = f'<a class="lnk" href="{html.escape(link)}" target="_blank">{html.escape(link)}</a>' if link else ''
doc = f"""<!doctype html><html><head><meta charset="utf-8"><title>{html.escape(spec.get('title','Visuals'))}</title>
<style>
:root {{ color-scheme: dark; }}
body {{ margin: 0; padding: 24px; background: #0f1419; color: #e6edf3; font: 14px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }}
header {{ max-width: 1400px; margin: 0 auto 20px; border-bottom: 1px solid #26303d; padding-bottom: 12px; }}
h1 {{ margin: 0 0 6px; font-size: 18px; }}
.sum {{ color: #9fb0c3; margin: 0 0 6px; }}
.lnk {{ color: #58a6ff; font-size: 12px; text-decoration: none; }}
.grid {{ max-width: 1400px; margin: 0 auto; display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 16px; align-items: start; }}
.card {{ margin: 0; background: #161d26; border: 1px solid #26303d; border-radius: 12px; padding: 12px; }}
.cap {{ font-weight: 600; font-size: 13px; margin-bottom: 10px; color: #d2dce6; }}
.card img {{ width: 100%; height: auto; border-radius: 8px; display: block; cursor: zoom-in; background: #0b0f14; }}
.miss {{ color: #f85149; font-size: 12px; padding: 12px 0; }}
#lb {{ position: fixed; inset: 0; background: rgba(0,0,0,.88); display: none; align-items: center; justify-content: center; padding: 24px; cursor: zoom-out; z-index: 99; }}
#lb img {{ max-width: 95vw; max-height: 95vh; border-radius: 8px; box-shadow: 0 12px 40px rgba(0,0,0,.6); }}
</style></head><body>
<header><h1>{html.escape(spec.get('title','Visuals'))}</h1><p class="sum">{html.escape(spec.get('summary',''))}</p>{link_html}</header>
<main class="grid">{''.join(cards)}</main>
<div id="lb" onclick="this.style.display='none'"><img id="lbimg"/></div>
<script>function zoom(el){{var lb=document.getElementById('lb');document.getElementById('lbimg').src=el.src;lb.style.display='flex';}}document.addEventListener('keydown',function(e){{if(e.key==='Escape')document.getElementById('lb').style.display='none';}});</script>
</body></html>"""
out.write_text(doc, encoding='utf-8')
port = 19471
def up():
    try:
        with socket.create_connection(('127.0.0.1', port), timeout=0.2):
            return True
    except OSError:
        return False
if not up():
    srv = r'''
import http.server, os, re, subprocess, sys, time
port, vdir, rex_bin = int(sys.argv[1]), sys.argv[2], sys.argv[3]
os.chdir(vdir)
last_hit = [time.monotonic()]
class H(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        last_hit[0] = time.monotonic()
        super().do_GET()
    def log_message(self, *args):
        pass
httpd = http.server.ThreadingHTTPServer(('127.0.0.1', port), H)
httpd.timeout = 5
while time.monotonic() - last_hit[0] < 300:
    httpd.handle_request()
httpd.server_close()
try:
    out = subprocess.check_output([rex_bin, 'forward', 'ls'], text=True, stderr=subprocess.DEVNULL)
    for line in out.splitlines():
        if f'127.0.0.1:{port}' in line:
            parts = line.split()
            if len(parts) >= 2:
                subprocess.run([rex_bin, 'forward', 'close', parts[1]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
except Exception:
    pass
'''
    subprocess.Popen(
        [sys.executable, '-c', srv, str(port), str(vdir), sys.argv[2]],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        start_new_session=True, close_fds=True,
    )
    for _ in range(20):
        if up():
            break
        time.sleep(0.05)
print(f'http://127.0.0.1:{port}/{out.name}')
]==]
  local gallery_url, err = run_capture({ "python3", "-c", py, spec, REX_BIN })
  if err or not gallery_url then return nil, err or "gallery build failed" end
  gallery_url = trim(gallery_url)
  if gallery_url == "" then return nil, "empty gallery url" end
  return run_capture({ REX_OPEN_BIN, gallery_url })
end

bt.keys["enter"] = function(blk)
  local items = active_items(blk)
  local it = items[blk.state.cursor or 1]
  if not it then return end
  if blk.state.tab == 1 then
    local _, err = run_capture({
      REX_BIN, "do", "-b", tostring(blk.id), "firstmate_decision",
      "item_id=" .. tostring(it.id),
      "chat_block=" .. tostring(blk.cache.chat_block or ""),
    })
    if err then set_msg(blk, "Modal error: " .. tostring(err)) end
  elseif it.block_id and it.block_id ~= "" then
    run_capture({ REX_BIN, "block", "focus", it.block_id })
    set_msg(blk, "Focused " .. it.id)
  elseif it.url and it.url ~= "" then
    local _, err = open_url(it.url)
    set_msg(blk, err and ("Open failed: " .. tostring(err)) or ("Opened " .. it.url))
  end
end

bt.keys["o"] = function(blk)
  local items = active_items(blk)
  local it = items[blk.state.cursor or 1]
  if not it or not it.url or it.url == "" then
    set_msg(blk, "No URL on this item")
    return
  end
  local _, err = open_url(it.url)
  set_msg(blk, err and ("Open failed: " .. tostring(err)) or ("Opened " .. it.url))
end

bt.keys["a"] = function(blk)
  if blk.state.tab ~= 1 then return end
  local items = active_items(blk)
  local it = items[blk.state.cursor or 1]
  if not it then return end
  local note = string.format("[deck-action] approved %s (%s): %s", tostring(it.id), tostring(it.kind or "DECISION"), tostring(it.summary or ""))
  local _, err = run_capture({ INBOX_SH, "note", "--", note })
  remove_deck_need(it.id)
  blk.state.drawer = false
  load_snapshot(blk, false)
  if err then
    set_msg(blk, "Inbox error: " .. tostring(err))
  else
    set_msg(blk, "✓ Approved " .. tostring(it.id) .. " — notified Firstmate")
  end
end

bt.keys["x"] = function(blk)
  if blk.state.tab ~= 1 then return end
  local items = active_items(blk)
  local it = items[blk.state.cursor or 1]
  if not it then return end
  if remove_deck_need(it.id) then
    blk.state.drawer = false
    load_snapshot(blk, false)
    set_msg(blk, "Dismissed " .. tostring(it.id))
  else
    set_msg(blk, "Backlog/worker hold — answer in chat")
  end
end

bt.keys["f"] = function(blk)
  local items = active_items(blk)
  local it = items[blk.state.cursor or 1]
  local target = (it and it.block_id and it.block_id ~= "") and it.block_id or blk.cache.chat_block
  if target and target ~= "" then
    run_capture({ "rex", "block", "focus", target })
    set_msg(blk, target == blk.cache.chat_block and "Focused chat pane" or ("Focused " .. target))
  else
    set_msg(blk, "No target block")
  end
end

bt.methods.refresh = function(blk)
  load_snapshot(blk, true)
  return { ok = true }
end

bt.methods.state = function(blk)
  local ql = {}
  for _, q in ipairs(blk.cache.quota or {}) do table.insert(ql, q.label) end
  return {
    tab = TABS[blk.state.tab or 1],
    needs = #(blk.cache.needs or {}),
    fleet = #(blk.cache.fleet or {}),
    prs = #(blk.cache.prs or {}),
    quota = #(blk.cache.quota or {}),
    quota_labels = table.concat(ql, ", "),
    disk_free_gb = blk.cache.disk or 0,
  }
end

-- =============================================================================
-- Native Floating Decision Modal (com.firstmate.decision)
-- Word-wraps long descriptions and multi-sentence choices across a centered layer.
-- =============================================================================
local function wrap_lines(s, width)
  s = tostring(s or "")
  if width < 8 then return { s } end
  local ok, lines = pcall(rex.text.wrap, s, width)
  if ok and type(lines) == "table" and #lines > 0 then return lines end
  if ok and type(lines) == "string" then
    local out = {}
    for ln in (lines .. "\n"):gmatch("(.-)\n") do table.insert(out, ln) end
    return out
  end
  return { trunc(s, width) }
end

local function wrap_multiline(s, width)
  local out = {}
  s = tostring(s or "")
  if s == "" then return out end
  s = s:gsub("\\r\\n", "\n"):gsub("\\n", "\n"):gsub("\\t", "  "):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\t", "  ")
  for raw in (s .. "\n"):gmatch("(.-)\n") do
    if trim(raw) == "" then
      table.insert(out, "")
    else
      for _, ln in ipairs(wrap_lines(raw, width)) do
        table.insert(out, ln)
      end
    end
  end
  return out
end

local function build_need_detail_lines(it, inner_w)
  local lines = {}
  if not it then return lines end
  if it.summary and it.summary ~= "" then
    for _, ln in ipairs(wrap_multiline(it.summary, inner_w)) do
      table.insert(lines, { kind = "summary", text = ln })
    end
  end
  if it.details and it.details ~= "" then
    table.insert(lines, { kind = "blank", text = "" })
    for _, ln in ipairs(wrap_multiline(it.details, inner_w)) do
      if ln == "" then
        table.insert(lines, { kind = "blank", text = "" })
      elseif ln:match("^#+%s+") or ln:match("^%-%-%-") then
        table.insert(lines, { kind = "hdr", text = ln:gsub("^#+%s+", "") })
      else
        table.insert(lines, { kind = "body", text = ln })
      end
    end
  end
  if it.url and it.url ~= "" then
    table.insert(lines, { kind = "blank", text = "" })
    table.insert(lines, { kind = "link", text = it.url })
  end
  if type(it.images) == "table" and #it.images > 0 then
    table.insert(lines, { kind = "visuals", text = tostring(#it.images) .. " screenshot(s) — press [v] to view" })
  end
  if type(it.options) == "table" and #it.options > 0 then
    table.insert(lines, { kind = "blank", text = "" })
    table.insert(lines, { kind = "hdr", text = "Options (press 1-" .. tostring(#it.options) .. " or Enter for modal):" })
    local opt_w = math.max(8, inner_w - 4)
    for oi, opt in ipairs(it.options) do
      local olines = wrap_multiline(tostring(opt or ""), opt_w)
      for li, ln in ipairs(olines) do
        table.insert(lines, {
          kind = li == 1 and "opt_first" or "opt_cont",
          idx = oi,
          text = ln,
        })
      end
    end
  end
  return lines
end

local function find_need_by_id(target_id)
  local _, needs = load_fleet_and_needs()
  for _, it in ipairs(needs) do
    if tostring(it.id) == tostring(target_id) then return it end
  end
  return nil
end

local modal = rex.block_type{
  name = "com.firstmate.decision",
  title = "Firstmate Decision",
  description = "Floating modal for reviewing and answering Firstmate decisions",

  create = function(blk)
    blk.cache.item_id = (blk.options and blk.options.item_id) or ""
    blk.cache.chat_block = (blk.options and blk.options.chat_block) or ""
    blk.state.choice = 1
    blk.state.scroll = 0
    blk.cache.item = find_need_by_id(blk.cache.item_id)
    blk:set_title(blk.cache.item_id ~= "" and ("Decision · " .. blk.cache.item_id) or "Decision")
    blk:redraw()
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 30 or h < 10 then
      frame:print(2, 2, S_MUTED("Resize modal larger"))
      return
    end

    local it = blk.cache.item
    local title = it and (tostring(it.kind or "DECISION") .. " · " .. tostring(it.id)) or "Decision"
    draw_box(frame, 1, 1, w, h - 1, S_BORDER_WRN, title, S_AMBER, "Esc to close")

    local inner_w = math.max(12, w - 6)

    if not it then
      frame:print(4, 3, S_MUTED("This item was already resolved or cleared."))
    else
      -- Build top scrollable context rows (summary, details, link, visuals)
      local body_rows = {}
      for _, ln in ipairs(wrap_multiline(it.summary, inner_w)) do
        table.insert(body_rows, { kind = "summary", text = ln })
      end
      if it.details and it.details ~= "" then
        table.insert(body_rows, { kind = "blank" })
        for _, ln in ipairs(wrap_multiline(it.details, inner_w)) do
          if ln == "" then
            table.insert(body_rows, { kind = "blank" })
          elseif ln:match("^#+%s+") then
            table.insert(body_rows, { kind = "hdr", text = ln:gsub("^#+%s+", "") })
          else
            table.insert(body_rows, { kind = "body", text = ln })
          end
        end
      end
      if it.url and it.url ~= "" then
        table.insert(body_rows, { kind = "blank" })
        table.insert(body_rows, { kind = "link", text = it.url })
      end
      local imgs = (type(it.images) == "table" and #it.images > 0) and it.images or nil
      if imgs then
        table.insert(body_rows, { kind = "visuals", text = tostring(#imgs) .. " screenshot(s) — press [v] to view side-by-side" })
      end

      -- Build bottom pinned options/actions rows so choices are never cut off
      local opt_rows = {}
      local opts = (type(it.options) == "table" and #it.options > 0) and it.options or nil
      if opts then
        local sel_idx = math.max(1, math.min(blk.state.choice or 1, #opts))
        blk.state.choice = sel_idx
        for oi, opt in ipairs(opts) do
          local olines = wrap_multiline(tostring(opt or ""), math.max(10, inner_w - 6))
          for li, ln in ipairs(olines) do
            table.insert(opt_rows, { kind = "opt", oi = oi, li = li, sel = (oi == sel_idx), text = ln })
          end
        end
      else
        table.insert(opt_rows, { kind = "actions" })
      end

      -- Allocate vertical space: pin options at bottom (up to half the modal), rest for scrollable context
      local total_inner_h = math.max(3, h - 4)
      local opt_h = math.min(#opt_rows, math.max(2, math.floor(total_inner_h * 0.45)))
      local body_h = math.max(1, total_inner_h - opt_h - 1) -- 1 row for divider
      local max_scroll = math.max(0, #body_rows - body_h)
      blk.state.scroll = math.max(0, math.min(blk.state.scroll or 0, max_scroll))

      -- Draw top scrollable context
      local y = 3
      for i = blk.state.scroll + 1, math.min(#body_rows, blk.state.scroll + body_h) do
        local r = body_rows[i]
        if r.kind == "summary" then
          frame:print(4, y, S_BOLD(trunc(r.text, inner_w)))
        elseif r.kind == "hdr" then
          frame:print(4, y, S_ACCENT(trunc(r.text, inner_w)))
        elseif r.kind == "body" then
          frame:print(4, y, S_TEXT(trunc(r.text, inner_w)))
        elseif r.kind == "link" then
          frame:print(4, y, S_MUTED("Link: "), S_ACCENT(trunc(r.text, math.max(8, inner_w - 6))))
        elseif r.kind == "visuals" then
          frame:print(4, y, S_MUTED("Visuals: "), S_GREEN(trunc(r.text, math.max(8, inner_w - 9))))
        end
        frame:print(w - 1, y, S_TEXT(" "), S_BORDER_WRN("│"))
        y = y + 1
      end

      -- Draw divider with scroll indicator
      local sep_y = 3 + body_h
      local left_lbl = opts and (" Options (1-" .. tostring(#opts) .. " or ↑↓ + Enter) ") or " Actions "
      local right_lbl = ""
      if max_scroll > 0 then
        local pct = math.floor((blk.state.scroll / max_scroll) * 100 + 0.5)
        right_lbl = string.format(" %s %d%% (J/K or d/u to scroll) ", blk.state.scroll < max_scroll and "↓" or "↑", pct)
      end
      local dash_n = math.max(0, w - 3 - rex.text.width(left_lbl) - rex.text.width(right_lbl))
      frame:print(1, sep_y, S_BORDER_WRN("├─"), S_AMBER(left_lbl), S_BORDER_WRN(string.rep("─", dash_n)), S_MUTED(right_lbl), S_BORDER_WRN("┤"))

      -- Draw pinned options (auto-scrolled if there are many wrapped options)
      local opt_start = 1
      if #opt_rows > opt_h and opts then
        local sel_first, sel_last = 1, 1
        for idx, r in ipairs(opt_rows) do
          if r.sel then
            if sel_first == 1 and not opt_rows[1].sel then sel_first = idx end
            sel_last = idx
          end
        end
        if sel_last > opt_h then
          opt_start = math.max(1, math.min(sel_last - opt_h + 1, #opt_rows - opt_h + 1))
        end
      end
      local oy = sep_y + 1
      for i = opt_start, math.min(#opt_rows, opt_start + opt_h - 1) do
        local r = opt_rows[i]
        if r.kind == "opt" then
          if r.sel then frame:print(3, oy, S_SEL_BG(string.rep(" ", w - 4))) end
          local st_txt = r.sel and S_SEL_BG or S_TEXT
          if r.li == 1 then
            local badge_st = r.sel and S_BTN_OK or S_KEY
            frame:print(4, oy, badge_st(" " .. tostring(r.oi) .. " "), st_txt(" " .. trunc(r.text, math.max(8, inner_w - 5))))
          else
            frame:print(4, oy, st_txt("    " .. trunc(r.text, math.max(8, inner_w - 5))))
          end
        elseif r.kind == "actions" then
          local flbl = (it.block_id and it.block_id ~= "") and " [f] Focus worker " or " [f] Focus chat "
          frame:print(4, oy, S_BTN_OK(" [a] Approve & notify "), "  ", S_BTN_ACT(flbl), "  ", S_KEY(" [x] Dismiss "))
        end
        frame:print(w - 1, oy, S_TEXT(" "), S_BORDER_WRN("│"))
        oy = oy + 1
      end
    end

    -- Bottom hint bar
    local fy = h
    local opts = (it and type(it.options) == "table" and #it.options > 0) and it.options or nil
    local has_imgs = (it and type(it.images) == "table" and #it.images > 0)
    local hints = opts
      and { { "1-" .. tostring(#opts), "pick" }, { "j/k", "opt" }, { "J/K", "scroll" } }
      or { { "a", "approve" }, { "J/K", "scroll" } }
    if has_imgs then table.insert(hints, { "v", "visuals" }) end
    table.insert(hints, { "o", "link" })
    table.insert(hints, { "f", "chat" })
    table.insert(hints, { "x", "dismiss" })
    table.insert(hints, { "Esc", "close" })
    local fx = 2
    for _, hpair in ipairs(hints) do
      local k_txt = " " .. hpair[1] .. " "
      local l_txt = " " .. hpair[2] .. " "
      if fx + rex.text.width(k_txt) + rex.text.width(l_txt) <= w then
        frame:print(fx, fy, S_KEY(k_txt), S_MUTED(l_txt))
      end
      fx = fx + rex.text.width(k_txt) + rex.text.width(l_txt)
    end
  end,
}

local function modal_pick(blk, idx)
  local it = blk.cache.item
  if not it or type(it.options) ~= "table" or not it.options[idx] then return end
  local choice = tostring(it.options[idx])
  local note = string.format("[deck-choice] %s: option %d (%s)", tostring(it.id), idx, choice)
  run_capture({ INBOX_SH, "note", "--", note })
  remove_deck_need(it.id)
  blk:close()
end

for n = 1, 9 do
  modal.keys[tostring(n)] = function(blk) modal_pick(blk, n) end
end
modal.keys["j"] = function(blk)
  local it = blk.cache.item
  if it and type(it.options) == "table" and #it.options > 0 then
    blk.state.choice = math.min(#it.options, (blk.state.choice or 1) + 1)
    blk:redraw()
  end
end
modal.keys["down"] = modal.keys["j"]
modal.keys["k"] = function(blk)
  local it = blk.cache.item
  if it and type(it.options) == "table" and #it.options > 0 then
    blk.state.choice = math.max(1, (blk.state.choice or 1) - 1)
    blk:redraw()
  end
end
modal.keys["up"] = modal.keys["k"]
modal.keys["J"] = function(blk) blk.state.scroll = (blk.state.scroll or 0) + 2; blk:redraw() end
modal.keys["d"] = function(blk) blk.state.scroll = (blk.state.scroll or 0) + 6; blk:redraw() end
modal.keys[" "] = modal.keys["d"]
modal.keys["pagedown"] = modal.keys["d"]
modal.keys["ctrl+d"] = modal.keys["d"]
modal.keys["K"] = function(blk) blk.state.scroll = math.max(0, (blk.state.scroll or 0) - 2); blk:redraw() end
modal.keys["u"] = function(blk) blk.state.scroll = math.max(0, (blk.state.scroll or 0) - 6); blk:redraw() end
modal.keys["pageup"] = modal.keys["u"]
modal.keys["ctrl+u"] = modal.keys["u"]
modal.keys["enter"] = function(blk)
  local it = blk.cache.item
  if not it then blk:close(); return end
  if type(it.options) == "table" and #it.options > 0 then
    modal_pick(blk, blk.state.choice or 1)
  else
    local note = string.format("[deck-action] approved %s (%s): %s", tostring(it.id), tostring(it.kind or "DECISION"), tostring(it.summary or ""))
    run_capture({ INBOX_SH, "note", "--", note })
    remove_deck_need(it.id)
    blk:close()
  end
end
modal.keys["a"] = function(blk)
  local it = blk.cache.item
  if not it then blk:close(); return end
  local note = string.format("[deck-action] approved %s (%s): %s", tostring(it.id), tostring(it.kind or "DECISION"), tostring(it.summary or ""))
  run_capture({ INBOX_SH, "note", "--", note })
  remove_deck_need(it.id)
  blk:close()
end
modal.keys["x"] = function(blk)
  local it = blk.cache.item
  if it then remove_deck_need(it.id) end
  blk:close()
end
modal.keys["f"] = function(blk)
  local it = blk.cache.item
  local target = (it and it.block_id and it.block_id ~= "") and it.block_id or blk.cache.chat_block
  if target and target ~= "" then
    run_capture({ "rex", "block", "focus", target })
  end
  blk:close()
end
modal.keys["o"] = function(blk)
  local it = blk.cache.item
  if it and it.url and it.url ~= "" then open_url(it.url) end
end
modal.keys["v"] = function(blk)
  local it = blk.cache.item
  if it and type(it.images) == "table" and #it.images > 0 then open_visuals(it) end
end
modal.keys["c"] = function(blk)
  local it = blk.cache.item
  if it and it.url and it.url ~= "" then blk:copy(it.url) end
end
modal.keys["escape"] = function(blk) blk:close() end
modal.keys["q"] = function(blk) blk:close() end

-- =============================================================================
-- 4 Dedicated Cockpit Blocks (Infinitary 3-column layout around center chat):
--   Top-left:     com.firstmate.fleet
--   Bottom-left:  com.firstmate.review
--   Top-right:    com.firstmate.needs
--   Bottom-right: com.firstmate.quota
-- =============================================================================

local function draw_footer(frame, w, h, msg, hints)
  local fy = h
  if msg then
    frame:print(2, fy, S_ACCENT("▸ "), S_BOLD(trunc(msg, math.max(4, w - 4))))
    return
  end
  local fx = 2
  for _, hp in ipairs(hints) do
    local k_txt = " " .. hp[1] .. " "
    local l_txt = " " .. hp[2] .. " "
    if fx + rex.text.width(k_txt) + rex.text.width(l_txt) <= w then
      frame:print(fx, fy, S_KEY(k_txt), S_MUTED(l_txt))
    end
    fx = fx + rex.text.width(k_txt) + rex.text.width(l_txt)
  end
end

-- 1. Fleet (Top-Left)
local b_fleet = rex.block_type{
  name = "com.firstmate.fleet",
  title = "Fleet",
  description = "Live & parked Firstmate workers",

  create = function(blk)
    blk.state.cursor = 1
    blk.cache.fleet = {}
    blk:set_title("Fleet")
    local function refresh()
      local fleet = load_fleet_and_needs()
      blk.cache.fleet = fleet
      blk:set_title(#fleet > 0 and ("Fleet (" .. tostring(#fleet) .. ")") or "Fleet")
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.05, refresh)
    blk:every(3, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 18 or h < 6 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local items = blk.cache.fleet or {}
    local n = #items
    local inner_w = math.max(8, w - 4)
    local card_h = math.max(4, h - 1)
    draw_box(frame, 1, 1, w, card_h, S_BORDER_ACT, "Fleet", S_ACCENT, tostring(n))

    local max_rows = math.max(1, card_h - 2)
    if n == 0 then
      frame:print(3, 2, S_MUTED(trunc("No active workers.", inner_w)))
    else
      local cursor = math.max(1, math.min(blk.state.cursor or 1, n))
      blk.state.cursor = cursor
      local offset = cursor > max_rows and (cursor - max_rows) or 0
      for r = 1, math.min(max_rows, n - offset) do
        local idx = offset + r
        local it = items[idx]
        local ry = 1 + r
        local sel = (idx == cursor)
        local st_t = sel and S_SEL_BG or S_TEXT
        local st_m = sel and S_SEL_MUTED or S_MUTED
        if sel then frame:print(2, ry, S_SEL_BG(string.rep(" ", w - 2))) end
        local id_w = math.min(18, math.max(8, inner_w - 13))
        local det_w = math.max(0, inner_w - 12 - id_w)
        if det_w >= 6 then
          frame:print(3, ry, badge_span(it.state, sel, 10), st_t(" "), st_t(pad_right(it.id, id_w)), st_t(" "), st_m(trunc(it.status, det_w)))
        else
          frame:print(3, ry, badge_span(it.state, sel, 10), st_t(" "), st_t(trunc(it.id, math.max(4, inner_w - 11))))
        end
        frame:print(w - 1, ry, st_t(" "), S_BORDER_ACT("│"))
      end
    end
    draw_footer(frame, w, h, blk.cache.msg, { { "j/k", "move" }, { "Enter", "linear" }, { "r", "refresh" } })
  end,
}
local function linear_url_for(tid, text)
  local function clean_url(u)
    return (u:gsub("[%)%.,%]`'\"]+$", ""))
  end
  if text and text ~= "" then
    local direct = text:match("(https://linear%.app/%S+)")
    if direct then return clean_url(direct) end
  end
  if tid and tid ~= "" then
    for _, fname in ipairs({ "brief.md", "launch-brief.md" }) do
      local body = read_file(DATA_DIR .. "/" .. tid .. "/" .. fname)
      if body then
        local u = body:match("(https://linear%.app/%S+)")
        if u then return clean_url(u) end
      end
    end
    local pfx, num = tid:match("^(%a+)%-(%d+)")
    if pfx and num then
      return "https://linear.app/terros/issue/" .. string.upper(pfx) .. "-" .. num
    end
  end
  if text and text ~= "" then
    local key = text:match("(%u+%-%d+)")
    if key then
      return "https://linear.app/terros/issue/" .. key
    end
  end
  return nil
end

b_fleet.keys["j"] = function(blk) local n = #(blk.cache.fleet or {}); if n > 0 then blk.state.cursor = math.min(n, (blk.state.cursor or 1) + 1); blk:redraw() end end
b_fleet.keys["down"] = b_fleet.keys["j"]
b_fleet.keys["k"] = function(blk) local n = #(blk.cache.fleet or {}); if n > 0 then blk.state.cursor = math.max(1, (blk.state.cursor or 1) - 1); blk:redraw() end end
b_fleet.keys["up"] = b_fleet.keys["k"]
b_fleet.keys["enter"] = function(blk)
  local items = blk.cache.fleet or {}
  local it = items[blk.state.cursor or 1]
  if not it then return end
  local url = linear_url_for(it.id, it.status)
  if url and url ~= "" then
    local _, err = open_url(url)
    blk.cache.msg = err and ("Open failed: " .. tostring(err)) or ("Opened " .. (url:match("issue/([^/%?]+)") or url))
  else
    blk.cache.msg = "No Linear link for " .. tostring(it.id)
  end
  blk.cache.msg_until = rex.time.monotonic() + 3
  blk:redraw()
end
b_fleet.keys["o"] = b_fleet.keys["enter"]
b_fleet.keys["l"] = function(blk)
  local it = (blk.cache.fleet or {})[blk.state.cursor or 1]
  if not it then return end
  local _, err = run_capture({ REX_BIN, "do", "-b", tostring(blk.id), "firstmate_worker_log", "task_id=" .. tostring(it.id or "") })
  if err then set_msg(blk, "Log err: " .. tostring(err)) end
end
b_fleet.keys["t"] = function(blk)
  local _, err = run_capture({ REX_BIN, "do", "-b", tostring(blk.id), "firstmate_telemetry" })
  if err then set_msg(blk, "Telemetry err: " .. tostring(err)) end
end
b_fleet.keys["d"] = function(blk)
  local _, err = run_capture({ REX_BIN, "do", "-b", tostring(blk.id), "firstmate_disk_audit" })
  if err then set_msg(blk, "Disk err: " .. tostring(err)) end
end
b_fleet.keys["r"] = function(blk) if blk.cache.refresh then blk.cache.refresh() end end
b_fleet.keys["q"] = function(blk) blk:close() end

-- 2. In Review (Bottom-Left)
local b_review = rex.block_type{
  name = "com.firstmate.review",
  title = "In Review",
  description = "Open PRs created by Firstmate workers",

  create = function(blk)
    blk.state.cursor = 1
    blk.cache.prs = {}
    blk.cache.loaded = false
    blk:set_title("In Review")
    local function refresh()
      local _, _, tracked_urls = load_fleet_and_needs()
      local prs = load_worker_prs(tracked_urls)
      blk.cache.prs = prs
      blk.cache.loaded = true
      blk:set_title(#prs > 0 and ("In Review (" .. tostring(#prs) .. ")") or "In Review")
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.1, refresh)
    blk:every(30, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 18 or h < 6 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local items = blk.cache.prs or {}
    local n = #items
    local inner_w = math.max(8, w - 4)
    local card_h = math.max(4, h - 1)
    draw_box(frame, 1, 1, w, card_h, S_BORDER_ACT, "In Review", S_ACCENT, tostring(n))

    local max_rows = math.max(1, card_h - 2)
    if n == 0 then
      local empty = blk.cache.loaded and "No worker PRs in review." or "Loading PRs…"
      frame:print(3, 2, S_MUTED(trunc(empty, inner_w)))
    else
      local cursor = math.max(1, math.min(blk.state.cursor or 1, n))
      blk.state.cursor = cursor
      local offset = cursor > max_rows and (cursor - max_rows) or 0
      for r = 1, math.min(max_rows, n - offset) do
        local idx = offset + r
        local it = items[idx]
        local ry = 1 + r
        local sel = (idx == cursor)
        local bg = sel and "#1f293d" or nil
        local st_t = sel and S_SEL_BG or S_TEXT
        local st_m = sel and S_SEL_MUTED or S_MUTED
        if sel then frame:print(2, ry, S_SEL_BG(string.rep(" ", w - 2))) end
        local ci = it.ci or "-"
        local ci_sp = ci == "PASS" and rex.tui.style{ fg = "#3fb950", bg = bg, bold = true }("✓")
          or (ci == "FAIL" and rex.tui.style{ fg = "#f85149", bg = bg, bold = true }("✕")
          or (ci == "RUN" and rex.tui.style{ fg = "#58a6ff", bg = bg, bold = true }("◌")
          or st_m("-")))
        local pr_lbl = pad_right("#" .. tostring(it.number), 6)
        local title_w = math.max(4, inner_w - 19)
        frame:print(
          3, ry,
          rex.tui.style{ fg = "#58a6ff", bg = bg }(pr_lbl), st_t(" "),
          ci_sp, st_t(" "),
          badge_span(it.draft and "draft" or (it.decision or "review"), sel, 9), st_t(" "),
          st_t(trunc(it.title, title_w))
        )
        frame:print(w - 1, ry, st_t(" "), S_BORDER_ACT("│"))
      end
    end
    draw_footer(frame, w, h, blk.cache.msg, { { "j/k", "move" }, { "i", "inspect" }, { "Enter", "open" }, { "r", "refresh" } })
  end,
}
b_review.keys["j"] = function(blk) local n = #(blk.cache.prs or {}); if n > 0 then blk.state.cursor = math.min(n, (blk.state.cursor or 1) + 1); blk:redraw() end end
b_review.keys["down"] = b_review.keys["j"]
b_review.keys["k"] = function(blk) local n = #(blk.cache.prs or {}); if n > 0 then blk.state.cursor = math.max(1, (blk.state.cursor or 1) - 1); blk:redraw() end end
b_review.keys["up"] = b_review.keys["k"]
b_review.keys["r"] = function(blk) set_msg(blk, "Refreshing PRs…"); blk:after(0.01, function() if blk.cache.refresh then blk.cache.refresh() end end) end
b_review.keys["i"] = function(blk)
  local it = (blk.cache.prs or {})[blk.state.cursor or 1]
  if not it then return end
  local full_repo = it.full_repo or tostring(it.repo or "")
  local _, err = run_capture({
    REX_BIN, "do", "-b", tostring(blk.id), "firstmate_pr_inspect",
    "repo=" .. tostring(full_repo),
    "number=" .. tostring(it.number or ""),
  })
  if err then set_msg(blk, "Inspect err: " .. tostring(err)) end
end
b_review.keys["enter"] = function(blk)
  local it = (blk.cache.prs or {})[blk.state.cursor or 1]
  if it and it.url and it.url ~= "" then
    local _, err = open_url(it.url)
    set_msg(blk, err and ("Open failed: " .. tostring(err)) or ("Opened #" .. tostring(it.number)))
  end
end
b_review.keys["o"] = b_review.keys["enter"]
b_review.keys["q"] = function(blk) blk:close() end

-- 3. Needs You (Top-Right)
local b_needs = rex.block_type{
  name = "com.firstmate.needs",
  title = "Needs You",
  description = "Decisions, approvals, and holds waiting on you",

  create = function(blk)
    blk.state.cursor = 1
    blk.state.detail_scroll = 0
    blk.cache.needs = {}
    blk.cache.chat_block = (blk.options and blk.options.chat_block) or ""
    blk:set_title("Needs You")
    local function refresh()
      local _, needs = load_fleet_and_needs()
      blk.cache.needs = needs
      blk:set_title(#needs > 0 and ("Needs You (" .. tostring(#needs) .. ")") or "Needs You")
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.05, refresh)
    blk:every(3, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 18 or h < 6 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local items = blk.cache.needs or {}
    local n = #items
    local inner_w = math.max(8, w - 4)
    local card_h = math.max(4, h - 1)
    local b_st = n > 0 and S_BORDER_WRN or S_BORDER
    local t_st = n > 0 and S_AMBER or S_GREEN
    draw_box(frame, 1, 1, w, card_h, b_st, "Needs You", t_st, n > 0 and (tostring(n) .. " waiting") or "clear")

    local max_rows = math.max(1, card_h - 2)
    if n == 0 then
      frame:print(3, 2, S_GREEN("✓ "), S_MUTED(trunc("All clear — nothing waiting.", inner_w - 2)))
    else
      local cursor = math.max(1, math.min(blk.state.cursor or 1, n))
      blk.state.cursor = cursor
      local offset = cursor > max_rows and (cursor - max_rows) or 0
      for r = 1, math.min(max_rows, n - offset) do
        local idx = offset + r
        local it = items[idx]
        local ry = 1 + r
        local sel = (idx == cursor)
        local st_t = sel and S_SEL_BG or S_TEXT
        if sel then frame:print(2, ry, S_SEL_BG(string.rep(" ", w - 2))) end
        local id_w = math.min(18, math.max(8, inner_w - 13))
        local sum_w = math.max(0, inner_w - 12 - id_w)
        if sum_w >= 6 then
          frame:print(3, ry, badge_span(it.kind, sel, 10), st_t(" "), st_t(pad_right(it.id, id_w)), st_t(" "), st_t(trunc(it.summary, sum_w)))
        else
          frame:print(3, ry, badge_span(it.kind, sel, 10), st_t(" "), st_t(trunc(it.id, math.max(4, inner_w - 11))))
        end
        frame:print(w - 1, ry, st_t(" "), b_st("│"))
      end
    end
    local sel_item = items[blk.state.cursor or 1]
    local n_hints = { { "Enter", "open" } }
    if sel_item and type(sel_item.images) == "table" and #sel_item.images > 0 then
      table.insert(n_hints, { "v", "visuals" })
    end
    table.insert(n_hints, { "a", "ok" })
    table.insert(n_hints, { "x", "dismiss" })
    table.insert(n_hints, { "o", "link" })
    draw_footer(frame, w, h, blk.cache.msg, n_hints)
  end,
}
b_needs.keys["j"] = function(blk)
  local n = #(blk.cache.needs or {})
  if n > 0 then
    blk.state.cursor = math.min(n, (blk.state.cursor or 1) + 1)
    blk.state.detail_scroll = 0
    blk:redraw()
  end
end
b_needs.keys["down"] = b_needs.keys["j"]
b_needs.keys["k"] = function(blk)
  local n = #(blk.cache.needs or {})
  if n > 0 then
    blk.state.cursor = math.max(1, (blk.state.cursor or 1) - 1)
    blk.state.detail_scroll = 0
    blk:redraw()
  end
end
b_needs.keys["up"] = b_needs.keys["k"]
b_needs.keys["J"] = function(blk) blk.state.detail_scroll = (blk.state.detail_scroll or 0) + 2; blk:redraw() end
b_needs.keys["pagedown"] = function(blk) blk.state.detail_scroll = (blk.state.detail_scroll or 0) + 6; blk:redraw() end
b_needs.keys["ctrl+d"] = b_needs.keys["pagedown"]
b_needs.keys["K"] = function(blk) blk.state.detail_scroll = math.max(0, (blk.state.detail_scroll or 0) - 2); blk:redraw() end
b_needs.keys["pageup"] = function(blk) blk.state.detail_scroll = math.max(0, (blk.state.detail_scroll or 0) - 6); blk:redraw() end
b_needs.keys["ctrl+u"] = b_needs.keys["pageup"]
for n = 1, 9 do
  b_needs.keys[tostring(n)] = function(blk)
    local it = (blk.cache.needs or {})[blk.state.cursor or 1]
    if not it or type(it.options) ~= "table" or not it.options[n] then return end
    local choice = tostring(it.options[n])
    local note = string.format("[deck-choice] %s: option %d (%s)", tostring(it.id), n, choice)
    run_capture({ INBOX_SH, "note", "--", note })
    remove_deck_need(it.id)
    blk.state.detail_scroll = 0
    if blk.cache.refresh then blk.cache.refresh() end
    set_msg(blk, "✓ Picked #" .. tostring(n) .. " for " .. tostring(it.id))
  end
end
b_needs.keys["r"] = function(blk) if blk.cache.refresh then blk.cache.refresh() end end
b_needs.keys["enter"] = function(blk)
  local it = (blk.cache.needs or {})[blk.state.cursor or 1]
  if not it then return end
  local _, err = run_capture({
    REX_BIN, "do", "-b", tostring(blk.id), "firstmate_decision",
    "item_id=" .. tostring(it.id),
    "chat_block=" .. tostring(blk.cache.chat_block or ""),
  })
  if err then set_msg(blk, "Modal error: " .. tostring(err)) end
end
b_needs.keys["a"] = function(blk)
  local it = (blk.cache.needs or {})[blk.state.cursor or 1]
  if not it then return end
  local note = string.format("[deck-action] approved %s (%s): %s", tostring(it.id), tostring(it.kind or "DECISION"), tostring(it.summary or ""))
  run_capture({ INBOX_SH, "note", "--", note })
  remove_deck_need(it.id)
  if blk.cache.refresh then blk.cache.refresh() end
  set_msg(blk, "✓ Approved " .. tostring(it.id))
end
b_needs.keys["x"] = function(blk)
  local it = (blk.cache.needs or {})[blk.state.cursor or 1]
  if not it then return end
  if remove_deck_need(it.id) then
    if blk.cache.refresh then blk.cache.refresh() end
    set_msg(blk, "Dismissed " .. tostring(it.id))
  end
end
b_needs.keys["o"] = function(blk)
  local it = (blk.cache.needs or {})[blk.state.cursor or 1]
  if it and it.url and it.url ~= "" then open_url(it.url) end
end
b_needs.keys["v"] = function(blk)
  local it = (blk.cache.needs or {})[blk.state.cursor or 1]
  if it and type(it.images) == "table" and #it.images > 0 then
    local _, err = open_visuals(it)
    set_msg(blk, err and ("Visuals failed: " .. tostring(err)) or ("Opened " .. tostring(#it.images) .. " visual(s)"))
  end
end
b_needs.keys["f"] = function(blk)
  local it = (blk.cache.needs or {})[blk.state.cursor or 1]
  local target = (it and it.block_id and it.block_id ~= "") and it.block_id or blk.cache.chat_block
  if target and target ~= "" then run_capture({ REX_BIN, "block", "focus", target }) end
end
b_needs.keys["q"] = function(blk) blk:close() end
b_needs.methods.refresh = function(blk) if blk.cache.refresh then blk.cache.refresh() end; return { ok = true } end

-- 4. Quota (Bottom-Right)
local b_quota = rex.block_type{
  name = "com.firstmate.quota",
  title = "Quota",
  description = "Live model quota and free disk space",

  create = function(blk)
    blk.cache.quota = {}
    blk.cache.disk = 0
    blk:set_title("Quota")
    local function refresh()
      blk.cache.disk = disk_free_gb()
      local q = load_quota()
      if q then blk.cache.quota = q end
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.1, refresh)
    blk:every(900, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 18 or h < 5 then return end
    local card_h = math.max(4, h - 1)
    local disk_str = string.format("Disk %.0fG", blk.cache.disk or 0)
    draw_box(frame, 1, 1, w, card_h, S_BORDER, "Quota", S_BOLD, disk_str)

    local quota = blk.cache.quota or {}
    local inner_w = math.max(8, w - 4)
    if #quota == 0 then
      frame:print(3, 2, S_MUTED(trunc("Loading quota…", inner_w)))
    else
      local show_rst = w >= 24
      local val_w = w >= 26 and 6 or 5
      local rst_w = show_rst and 6 or 0
      local lbl_w = math.max(8, inner_w - val_w - rst_w - (show_rst and 2 or 1))
      for i = 1, math.min(card_h - 2, #quota) do
        local q = quota[i]
        local ry = 1 + i
        local lbl = pad_right(q.label or "?", lbl_w)
        if q.kind == "pct" then
          local pct = math.max(0, math.min(100, math.floor((q.value or 0) + 0.5)))
          local col = pct >= 40 and "#3fb950" or (pct >= 20 and "#d29922" or "#f85149")
          local st_pct = rex.tui.style{ fg = col, bold = true }
          local rst = (q.extra and q.extra ~= "") and q.extra or ""
          if show_rst then
            frame:print(3, ry, S_TEXT(lbl), " ", st_pct(pad_left(tostring(pct) .. "%", val_w)), " ", S_MUTED(pad_left(rst, rst_w)))
          else
            frame:print(3, ry, S_TEXT(lbl), " ", st_pct(pad_left(tostring(pct) .. "%", val_w)))
          end
        elseif q.kind == "usd" then
          local v = q.value or 0
          local usd = (v < 100 and val_w >= 6) and string.format("$%.2f", v) or string.format("$%.0f", v)
          if show_rst then
            frame:print(3, ry, S_TEXT(lbl), " ", S_GREEN(pad_left(usd, val_w)), " ", S_MUTED(pad_left(q.extra or "", rst_w)))
          else
            frame:print(3, ry, S_TEXT(lbl), " ", S_GREEN(pad_left(usd, val_w)))
          end
        else
          frame:print(3, ry, S_TEXT(lbl), " ", S_MUTED(pad_left("?", val_w)))
        end
        frame:print(w - 1, ry, S_TEXT(" "), S_BORDER("│"))
      end
    end
    if show_footer then
      draw_footer(frame, w, h, nil, { { "r", "refresh" }, { "q", "close" } })
    end
  end,
}
b_quota.keys["r"] = function(blk) blk:after(0.01, function() if blk.cache.refresh then blk.cache.refresh() end end) end
b_quota.keys["q"] = function(blk) blk:close() end
b_quota.methods.refresh = function(blk) if blk.cache.refresh then blk.cache.refresh() end; return { ok = true } end

-- 5. System Health (CPU, Memory, Disk — Linux & macOS)
local function read_cpu_times()
  if not IS_LINUX then return nil end
  local raw = read_file("/proc/stat")
  if not raw then return nil end
  local line = raw:match("^cpu%s+([^\r\n]+)")
  if not line then return nil end
  local nums = {}
  for n in line:gmatch("%d+") do table.insert(nums, tonumber(n)) end
  if #nums < 4 then return nil end
  local idle = (nums[4] or 0) + (nums[5] or 0)
  local total = 0
  for _, v in ipairs(nums) do total = total + v end
  return total, idle
end

local function read_cpu_pct_mac()
  local out = run_capture({ "top", "-l", "1", "-n", "0" })
  if not out then return nil end
  local u, s = out:match("CPU usage:%s*([%d%.]+)%%%s+user,%s*([%d%.]+)%%%s+sys")
  if not u then return nil end
  return math.max(0, math.min(100, math.floor((tonumber(u) or 0) + (tonumber(s) or 0) + 0.5)))
end

local function read_load1()
  if IS_LINUX then
    local raw = read_file("/proc/loadavg")
    if not raw then return "" end
    return raw:match("^([%d%.]+)") or ""
  end
  local out = run_capture({ "sysctl", "-n", "vm.loadavg" })
  if not out then return "" end
  return out:match("{%s*([%d%.]+)") or ""
end

local function read_mem_info()
  if IS_LINUX then
    local raw = read_file("/proc/meminfo")
    if not raw then return nil end
    local total_kb = tonumber(raw:match("MemTotal:%s+(%d+)"))
    local avail_kb = tonumber(raw:match("MemAvailable:%s+(%d+)"))
    if not total_kb or not avail_kb or total_kb == 0 then return nil end
    local used_kb = total_kb - avail_kb
    local pct = math.floor(used_kb / total_kb * 100 + 0.5)
    return {
      used_gb = used_kb / (1024 * 1024),
      total_gb = total_kb / (1024 * 1024),
      pct = pct,
    }
  end
  local tot_s = run_capture({ "sysctl", "-n", "hw.memsize" })
  local vm = run_capture({ "vm_stat" })
  local total_b = tonumber(trim(tot_s or ""))
  if not total_b or total_b == 0 or not vm then return nil end
  local pg = tonumber(vm:match("page size of (%d+) bytes")) or 4096
  local active = tonumber(vm:match("Pages active:%s*(%d+)")) or 0
  local wired = tonumber(vm:match("Pages wired down:%s*(%d+)")) or 0
  local comp = tonumber(vm:match("Pages occupied by compressor:%s*(%d+)")) or 0
  local used_b = (active + wired + comp) * pg
  local pct = math.max(0, math.min(100, math.floor(used_b / total_b * 100 + 0.5)))
  return {
    used_gb = used_b / (1024 * 1024 * 1024),
    total_gb = total_b / (1024 * 1024 * 1024),
    pct = pct,
  }
end

local function read_disk_info()
  local target = file_exists(FM_HOME) and FM_HOME or (HOME ~= "" and HOME or "/")
  local out = run_capture({ "df", "-Pk", target })
  if not out then return nil end
  local total_k, used_k, avail_k, pct = out:match("\n%S+%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%%")
  if not total_k then return nil end
  return {
    used_gb = math.floor((tonumber(used_k) or 0) / 1048576 + 0.5),
    total_gb = math.floor((tonumber(total_k) or 0) / 1048576 + 0.5),
    avail_gb = math.floor((tonumber(avail_k) or 0) / 1048576 + 0.5),
    pct = tonumber(pct) or 0,
  }
end

local function health_color(pct)
  if pct >= 85 then return "#f85149" end
  if pct >= 70 then return "#d29922" end
  return "#3fb950"
end

local b_health = rex.block_type{
  name = "com.firstmate.health",
  title = "System",
  description = "Host CPU, memory, and disk health",

  create = function(blk)
    blk.cache.cpu_pct = 0
    blk.cache.load1 = ""
    blk.cache.mem = nil
    blk.cache.disk = nil
    local t0, i0 = read_cpu_times()
    blk.cache.prev_total = t0
    blk.cache.prev_idle = i0
    blk:set_title("System")

    local function refresh()
      if IS_LINUX then
        local t1, i1 = read_cpu_times()
        if t1 and blk.cache.prev_total and t1 > blk.cache.prev_total then
          local dt = t1 - blk.cache.prev_total
          local di = i1 - blk.cache.prev_idle
          blk.cache.cpu_pct = math.max(0, math.min(100, math.floor((dt - di) / dt * 100 + 0.5)))
        end
        blk.cache.prev_total = t1
        blk.cache.prev_idle = i1
      else
        local cp = read_cpu_pct_mac()
        if cp then blk.cache.cpu_pct = cp end
      end
      blk.cache.load1 = read_load1()
      blk.cache.mem = read_mem_info()
      blk.cache.disk = read_disk_info()
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.5, refresh)
    blk:every(3, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 18 or h < 5 then return end
    local show_footer = h >= 6
    local card_h = show_footer and (h - 1) or h
    draw_box(frame, 1, 1, w, card_h, S_BORDER, "System", S_BOLD, nil)

    local inner_w = math.max(8, w - 4)
    local show_det = w >= 24
    local val_w = 5
    local det_w = show_det and 10 or 0
    local lbl_w = math.max(6, inner_w - val_w - det_w - (show_det and 2 or 1))

    local function draw_row(ry, label, pct, detail)
      if ry >= card_h then return end
      local col = health_color(pct or 0)
      local st_v = rex.tui.style{ fg = col, bold = true }
      local lbl = pad_right(label, lbl_w)
      if show_det then
        frame:print(3, ry, S_TEXT(lbl), " ", st_v(pad_left(tostring(pct or 0) .. "%", val_w)), " ", S_MUTED(pad_left(detail or "", det_w)))
      else
        frame:print(3, ry, S_TEXT(lbl), " ", st_v(pad_left(tostring(pct or 0) .. "%", val_w)))
      end
      frame:print(w - 1, ry, S_TEXT(" "), S_BORDER("│"))
    end

    draw_row(2, "CPU", blk.cache.cpu_pct or 0, (blk.cache.load1 ~= "" and ("ld " .. blk.cache.load1) or ""))

    local mem = blk.cache.mem
    if mem then
      draw_row(3, "Memory", mem.pct, string.format("%.0f/%.0fG", mem.used_gb, mem.total_gb))
    else
      frame:print(3, 3, S_MUTED(trunc("Memory …", inner_w)))
    end

    local dsk = blk.cache.disk
    if dsk then
      draw_row(4, "Disk", dsk.pct, string.format("%dG free", dsk.avail_gb))
    else
      frame:print(3, 4, S_MUTED(trunc("Disk …", inner_w)))
    end

    if show_footer then
      draw_footer(frame, w, h, nil, { { "r", "refresh" }, { "q", "close" } })
    end
  end,
}
b_health.keys["r"] = function(blk) if blk.cache.refresh then blk.cache.refresh() end end
b_health.keys["q"] = function(blk) blk:close() end
b_health.methods.refresh = function(blk) if blk.cache.refresh then blk.cache.refresh() end; return { ok = true } end

-- =============================================================================
-- 6. Pulse: main CI & Sentry Prod Android (Bottom-Left)
-- =============================================================================
local PULSE_REPOS = (type(LOCAL.pulse_repos) == "table") and LOCAL.pulse_repos or {}

local function load_main_ci()
  local rows = {}
  for _, repo in ipairs(PULSE_REPOS) do
    local short = repo:match("([^/]+)$") or repo
    local out = run_capture({
      "gh", "run", "list", "-R", repo, "--branch", "main", "--event", "push", "--limit", "8",
      "--json", "status,conclusion,headSha,name,url,updatedAt"
    })
    local picked = nil
    if out and out ~= "" then
      local ok, arr = pcall(rex.json.decode, out)
      if ok and type(arr) == "table" then
        for _, r in ipairs(arr) do
          local conc = string.lower(tostring(r.conclusion or ""))
          if conc ~= "skipped" and conc ~= "cancelled" then
            picked = r
            break
          end
        end
        if not picked and #arr > 0 then picked = arr[1] end
      end
    end
    if picked then
      local st = string.upper(tostring(picked.status or ""))
      local conc = string.upper(tostring(picked.conclusion or ""))
      local state = "PEND"
      if st == "IN_PROGRESS" or st == "QUEUED" or st == "WAITING" then
        state = "RUN"
      elseif conc == "SUCCESS" then
        state = "PASS"
      elseif conc == "FAILURE" or conc == "TIMED_OUT" or conc == "ACTION_REQUIRED" then
        state = "FAIL"
      elseif conc ~= "" then
        state = conc
      end
      local sha = tostring(picked.headSha or ""):sub(1, 7)
      table.insert(rows, {
        kind = "ci",
        id = short .. " main",
        state = state,
        detail = (sha ~= "" and (sha .. " ") or "") .. tostring(picked.name or ""),
        url = tostring(picked.url or ""),
      })
    else
      table.insert(rows, {
        kind = "ci",
        id = short .. " main",
        state = "PEND",
        detail = "no recent run",
        url = "https://github.com/" .. repo .. "/actions",
      })
    end
  end
  return rows
end

local function load_sentry_issues()
  local token = read_env_var(FM_HOME .. "/.env", "SENTRY_AUTH_TOKEN")
  if token == "" then return {} end
  local org = read_env_var(FM_HOME .. "/.env", "SENTRY_ORG")
  if org == "" then org = tostring(LOCAL.sentry_org or "") end
  local proj = read_env_var(FM_HOME .. "/.env", "SENTRY_PROJECT")
  if proj == "" then proj = tostring(LOCAL.sentry_project or "") end
  if org == "" or proj == "" then return {} end

  local out = run_capture({
    "curl", "-fsS", "--max-time", "10",
    "-H", "Authorization: Bearer " .. token,
    "--get", "https://sentry.io/api/0/projects/" .. org .. "/" .. proj .. "/issues/",
    "--data-urlencode", "query=is:unresolved !environment:debug !environment:dev !environment:development !environment:local",
    "--data-urlencode", "sort=date",
    "--data-urlencode", "limit=10",
  })
  if not out or out == "" then return {} end
  local ok, arr = pcall(rex.json.decode, out)
  if not ok or type(arr) ~= "table" then return {} end
  local rows = {}
  for _, it in ipairs(arr) do
    local sid = tostring(it.shortId or "?")
    local cnt = tostring(it.count or "0")
    local lvl = string.lower(tostring(it.level or "error"))
    local title = tostring(it.title or "")
    table.insert(rows, {
      kind = "sentry",
      id = sid,
      count = cnt,
      level = lvl,
      detail = title,
      url = tostring(it.permalink or ""),
    })
  end
  return rows
end

local b_pulse = rex.block_type{
  name = "com.firstmate.pulse",
  title = "Pulse",
  description = "main CI status & unresolved prod Android Sentry issues",

  create = function(blk)
    blk.state.cursor = 1
    blk.cache.items = {}
    blk.cache.loaded = false
    blk:set_title("Pulse")
    local function refresh()
      local snap = load_cockpit_snapshot()
      local ci = load_main_ci()
      local sentry = load_sentry_issues()
      local items = {}
      if snap and type(snap.pulse) == "table" then
        local p = snap.pulse
        local m24 = tonumber(p.merged_24h) or 0
        local d24 = tonumber(p.dispatched_24h) or 0
        local m7 = tonumber(p.merged_7d) or 0
        local tot = tonumber(p.total_merged) or 0
        local sp = make_sparkline(p.daily_7d)
        local det = string.format("24h %dm/%dd · 7d %dm · %d tot", m24, d24, m7, tot)
        if sp ~= "" then det = sp .. "  " .. det end
        table.insert(items, {
          kind = "velocity",
          id = "Velocity",
          detail = det,
          url = "",
        })
      end
      for _, r in ipairs(ci) do table.insert(items, r) end
      for _, r in ipairs(sentry) do table.insert(items, r) end
      blk.cache.items = items
      blk.cache.sentry_count = #sentry
      blk.cache.loaded = true
      blk:set_title(#sentry > 0 and ("Pulse (" .. tostring(#sentry) .. " Sentry)") or "Pulse")
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.2, refresh)
    blk:every(60, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 18 or h < 6 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local items = blk.cache.items or {}
    local n = #items
    local inner_w = math.max(8, w - 4)
    local card_h = math.max(4, h - 1)
    local has_fail = false
    for _, it in ipairs(items) do
      if it.kind == "ci" and it.state == "FAIL" then has_fail = true; break end
    end
    local b_st = has_fail and S_BORDER_WRN or S_BORDER
    local t_st = has_fail and S_AMBER or S_BOLD
    local badge = blk.cache.loaded and (tostring(blk.cache.sentry_count or 0) .. " sentry") or "loading"
    draw_box(frame, 1, 1, w, card_h, b_st, "Pulse", t_st, badge)

    local max_rows = math.max(1, card_h - 2)
    if n == 0 then
      local empty = blk.cache.loaded and "No CI or Sentry data." or "Loading Pulse…"
      frame:print(3, 2, S_MUTED(trunc(empty, inner_w)))
    else
      local cursor = math.max(1, math.min(blk.state.cursor or 1, n))
      blk.state.cursor = cursor
      local offset = cursor > max_rows and (cursor - max_rows) or 0
      for r = 1, math.min(max_rows, n - offset) do
        local idx = offset + r
        local it = items[idx]
        local ry = 1 + r
        local sel = (idx == cursor)
        local bg = sel and "#1f293d" or nil
        local st_t = sel and S_SEL_BG or S_TEXT
        local st_m = sel and S_SEL_MUTED or S_MUTED
        if sel then frame:print(2, ry, S_SEL_BG(string.rep(" ", w - 2))) end

        if it.kind == "velocity" then
          local st_ic = rex.tui.style{ fg = "#58a6ff", bg = bg, bold = true }("⚡")
          local lbl = pad_right(it.id, 12)
          local det_w = math.max(0, inner_w - 15)
          if det_w >= 4 then
            frame:print(3, ry, st_ic, st_t(" "), rex.tui.style{ fg = "#58a6ff", bg = bg, bold = true }(lbl), st_t(" "), st_t(trunc(it.detail, det_w)))
          else
            frame:print(3, ry, st_ic, st_t(" "), st_t(trunc(it.detail, math.max(4, inner_w - 2))))
          end
        elseif it.kind == "ci" then
          local st_ic
          if it.state == "PASS" then
            st_ic = rex.tui.style{ fg = "#3fb950", bg = bg, bold = true }("✓")
          elseif it.state == "FAIL" then
            st_ic = rex.tui.style{ fg = "#f85149", bg = bg, bold = true }("✕")
          elseif it.state == "RUN" then
            st_ic = rex.tui.style{ fg = "#58a6ff", bg = bg, bold = true }("◌")
          else
            st_ic = st_m("·")
          end
          local lbl = pad_right(it.id, 12)
          local det_w = math.max(0, inner_w - 15)
          if det_w >= 4 then
            frame:print(3, ry, st_ic, st_t(" "), st_t(lbl), st_t(" "), st_m(trunc(it.detail, det_w)))
          else
            frame:print(3, ry, st_ic, st_t(" "), st_t(trunc(it.id, math.max(4, inner_w - 2))))
          end
        else
          local ic_col = (it.level == "fatal") and "#f85149" or "#d29922"
          local st_ic = rex.tui.style{ fg = ic_col, bg = bg, bold = true }("!")
          local id_s = pad_right(it.id, 10)
          local cnt_s = pad_left("×" .. tostring(it.count), 4)
          local det_w = math.max(0, inner_w - 18)
          if det_w >= 4 then
            frame:print(3, ry, st_ic, st_t(" "), rex.tui.style{ fg = ic_col, bg = bg }(id_s), st_t(" "), st_m(cnt_s), st_t(" "), st_t(trunc(it.detail, det_w)))
          else
            frame:print(3, ry, st_ic, st_t(" "), rex.tui.style{ fg = ic_col, bg = bg }(trunc(it.id, math.max(4, inner_w - 7))), st_t(" "), st_m(cnt_s))
          end
        end
        frame:print(w - 1, ry, st_t(" "), b_st("│"))
      end
    end
    draw_footer(frame, w, h, blk.cache.msg, { { "j/k", "move" }, { "Enter", "open" }, { "t", "telemetry" }, { "d", "disk" }, { "r", "refresh" } })
  end,
}
b_pulse.keys["j"] = function(blk) local n = #(blk.cache.items or {}); if n > 0 then blk.state.cursor = math.min(n, (blk.state.cursor or 1) + 1); blk:redraw() end end
b_pulse.keys["down"] = b_pulse.keys["j"]
b_pulse.keys["k"] = function(blk) local n = #(blk.cache.items or {}); if n > 0 then blk.state.cursor = math.max(1, (blk.state.cursor or 1) - 1); blk:redraw() end end
b_pulse.keys["up"] = b_pulse.keys["k"]
b_pulse.keys["t"] = function(blk)
  local _, err = run_capture({ REX_BIN, "do", "-b", tostring(blk.id), "firstmate_telemetry" })
  if err then set_msg(blk, "Telemetry err: " .. tostring(err)) end
end
b_pulse.keys["d"] = function(blk)
  local _, err = run_capture({ REX_BIN, "do", "-b", tostring(blk.id), "firstmate_disk_audit" })
  if err then set_msg(blk, "Disk err: " .. tostring(err)) end
end
b_pulse.keys["r"] = function(blk) set_msg(blk, "Refreshing Pulse…"); blk:after(0.01, function() if blk.cache.refresh then blk.cache.refresh() end end) end
b_pulse.keys["enter"] = function(blk)
  local it = (blk.cache.items or {})[blk.state.cursor or 1]
  if not it then return end
  if it.kind == "velocity" then
    b_pulse.keys["t"](blk)
    return
  end
  if it.url and it.url ~= "" then
    local _, err = open_url(it.url)
    set_msg(blk, err and ("Open failed: " .. tostring(err)) or ("Opened " .. tostring(it.id)))
  end
end
b_pulse.keys["o"] = b_pulse.keys["enter"]
b_pulse.keys["q"] = function(blk) blk:close() end
b_pulse.methods.refresh = function(blk) if blk.cache.refresh then blk.cache.refresh() end; return { ok = true } end

-- =============================================================================
-- 7. Floating PR Check & Reviewer Inspector Modal
-- =============================================================================
local function load_pr_detail(repo, number)
  if not repo or repo == "" or not number or number == "" then return nil, "missing PR args" end
  local out, err = run_capture({
    "gh", "pr", "view", tostring(number), "-R", tostring(repo),
    "--json", "number,title,url,state,isDraft,headRefName,baseRefName,mergeStateStatus,reviewDecision,reviews,reviewRequests,statusCheckRollup"
  })
  if not out or out == "" then return nil, err or "empty gh response" end
  local ok, data = pcall(rex.json.decode, out)
  if not ok or type(data) ~= "table" then return nil, "invalid JSON" end

  -- Latest review verdict per author + pending requested reviewers
  local by_user = {}
  local order = {}
  for _, rv in ipairs(data.reviews or {}) do
    local login = (rv.author and rv.author.login) or ""
    local st = string.upper(tostring(rv.state or ""))
    if login ~= "" and st ~= "" then
      if not by_user[login] then table.insert(order, login) end
      if st == "APPROVED" or st == "CHANGES_REQUESTED" or by_user[login] == nil then
        by_user[login] = st
      end
    end
  end
  for _, rq in ipairs(data.reviewRequests or {}) do
    local login = rq.login or rq.name or rq.slug or ""
    if login ~= "" then
      if not by_user[login] then
        table.insert(order, login)
        by_user[login] = "PENDING"
      end
    end
  end
  local reviewers = {}
  for _, u in ipairs(order) do
    table.insert(reviewers, { login = u, state = by_user[u] })
  end

  local checks = {}
  for _, c in ipairs(data.statusCheckRollup or {}) do
    local name = tostring(c.name or c.context or "check")
    local conc = string.upper(tostring(c.conclusion or c.state or ""))
    local st = string.upper(tostring(c.status or ""))
    local state = "PEND"
    if conc == "FAILURE" or conc == "ERROR" or conc == "TIMED_OUT" or conc == "CANCELLED" then
      state = "FAIL"
    elseif conc == "SUCCESS" or conc == "NEUTRAL" or conc == "SKIPPED" then
      state = conc == "SKIPPED" and "SKIP" or "PASS"
    elseif st == "IN_PROGRESS" or st == "QUEUED" or st == "PENDING" or conc == "PENDING" or conc == "EXPECTED" then
      state = "RUN"
    end
    table.insert(checks, { name = name, state = state, url = tostring(c.detailsUrl or c.targetUrl or "") })
  end

  return {
    repo = repo,
    number = data.number,
    title = tostring(data.title or ""),
    url = tostring(data.url or ""),
    state = tostring(data.state or ""),
    draft = data.isDraft == true,
    head = tostring(data.headRefName or ""),
    base = tostring(data.baseRefName or ""),
    merge_state = tostring(data.mergeStateStatus or ""),
    decision = tostring(data.reviewDecision or ""),
    reviewers = reviewers,
    checks = checks,
  }
end

local b_pr_inspect = rex.block_type{
  name = "com.firstmate.pr_inspect",
  title = "PR Inspector",
  description = "Floating PR checks & reviewer status inspector",

  create = function(blk)
    blk.state.scroll = 0
    blk.cache.repo = (blk.options and blk.options.repo) or ""
    blk.cache.number = (blk.options and blk.options.number) or ""
    blk.cache.detail = nil
    blk.cache.err = nil
    blk:set_title("PR #" .. tostring(blk.cache.number))
    local function refresh()
      local d, err = load_pr_detail(blk.cache.repo, blk.cache.number)
      blk.cache.detail = d
      blk.cache.err = err
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.02, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 30 or h < 10 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local d = blk.cache.detail
    local title_hdr = (blk.cache.repo ~= "" and (blk.cache.repo .. " ") or "") .. "#" .. tostring(blk.cache.number)
    local badge = d and (d.draft and "DRAFT" or (d.decision ~= "" and d.decision or d.state)) or (blk.cache.err and "ERROR" or "loading")
    draw_box(frame, 1, 1, w, h - 1, S_BORDER_ACT, title_hdr, S_ACCENT, badge)

    local inner_w = math.max(12, w - 4)
    local max_y = h - 2
    if not d then
      local txt = blk.cache.err and ("Failed to load PR: " .. tostring(blk.cache.err)) or "Loading PR checks & reviewers…"
      frame:print(3, 3, S_MUTED(trunc(txt, inner_w)))
    else
      -- Build flat scrollable lines
      local lines = {}
      for _, ln in ipairs(rex.text.wrap(d.title, inner_w)) do
        table.insert(lines, { kind = "title", text = ln })
      end
      table.insert(lines, { kind = "muted", text = d.head .. " → " .. d.base .. (d.merge_state ~= "" and ("  ·  merge: " .. d.merge_state) or "") })
      table.insert(lines, { kind = "blank" })
      table.insert(lines, { kind = "hdr", text = "REVIEWERS (" .. tostring(#d.reviewers) .. ")" })
      if #d.reviewers == 0 then
        table.insert(lines, { kind = "muted", text = "No reviews or reviewers requested yet." })
      else
        for _, rv in ipairs(d.reviewers) do
          table.insert(lines, { kind = "reviewer", login = rv.login, state = rv.state })
        end
      end
      table.insert(lines, { kind = "blank" })
      table.insert(lines, { kind = "hdr", text = "CI CHECKS (" .. tostring(#d.checks) .. ")" })
      if #d.checks == 0 then
        table.insert(lines, { kind = "muted", text = "No checks reported." })
      else
        for _, c in ipairs(d.checks) do
          table.insert(lines, { kind = "check", name = c.name, state = c.state })
        end
      end

      local view_h = math.max(1, max_y - 1)
      local max_scroll = math.max(0, #lines - view_h)
      blk.state.scroll = math.max(0, math.min(blk.state.scroll or 0, max_scroll))
      local y = 2
      for i = blk.state.scroll + 1, math.min(#lines, blk.state.scroll + view_h) do
        local ln = lines[i]
        if ln.kind == "title" then
          frame:print(3, y, S_BOLD(trunc(ln.text, inner_w)))
        elseif ln.kind == "muted" then
          frame:print(3, y, S_MUTED(trunc(ln.text, inner_w)))
        elseif ln.kind == "hdr" then
          frame:print(3, y, S_ACCENT(trunc(ln.text, inner_w)))
        elseif ln.kind == "reviewer" then
          local st_col = ln.state == "APPROVED" and "#3fb950"
            or (ln.state == "CHANGES_REQUESTED" and "#f85149"
            or (ln.state == "PENDING" and "#d29922" or "#8b949e"))
          frame:print(3, y, rex.tui.style{ fg = st_col, bold = true }(pad_right(ln.state, 18)), S_TEXT(" "), S_TEXT(trunc(ln.login, math.max(4, inner_w - 19))))
        elseif ln.kind == "check" then
          local ic, col = "·", "#8b949e"
          if ln.state == "PASS" then ic, col = "✓", "#3fb950"
          elseif ln.state == "FAIL" then ic, col = "✕", "#f85149"
          elseif ln.state == "RUN" then ic, col = "◌", "#58a6ff"
          elseif ln.state == "SKIP" then ic, col = "-", "#8b949e"
          end
          frame:print(3, y, rex.tui.style{ fg = col, bold = true }(ic .. " " .. pad_right(ln.state, 5)), S_TEXT(" "), S_TEXT(trunc(ln.name, math.max(4, inner_w - 8))))
        end
        frame:print(w - 1, y, S_TEXT(" "), S_BORDER_ACT("│"))
        y = y + 1
      end
    end

    draw_footer(frame, w, h, blk.cache.msg, { { "j/k", "scroll" }, { "o", "open GitHub" }, { "c", "copy URL" }, { "r", "refresh" }, { "Esc", "close" } })
  end,
}
b_pr_inspect.keys["j"] = function(blk) blk.state.scroll = (blk.state.scroll or 0) + 1; blk:redraw() end
b_pr_inspect.keys["down"] = b_pr_inspect.keys["j"]
b_pr_inspect.keys["k"] = function(blk) blk.state.scroll = math.max(0, (blk.state.scroll or 0) - 1); blk:redraw() end
b_pr_inspect.keys["up"] = b_pr_inspect.keys["k"]
b_pr_inspect.keys["o"] = function(blk)
  local d = blk.cache.detail
  if d and d.url ~= "" then
    local _, err = open_url(d.url)
    set_msg(blk, err and ("Open failed: " .. tostring(err)) or "Opened in browser")
  end
end
b_pr_inspect.keys["c"] = function(blk)
  local d = blk.cache.detail
  if d and d.url ~= "" then blk:copy(d.url); set_msg(blk, "Copied PR URL") end
end
b_pr_inspect.keys["r"] = function(blk) set_msg(blk, "Refreshing…"); blk:after(0.01, function() if blk.cache.refresh then blk.cache.refresh() end end) end
b_pr_inspect.keys["escape"] = function(blk) blk:close() end
b_pr_inspect.keys["q"] = function(blk) blk:close() end

-- =============================================================================
-- Linear Task List Block (com.firstmate.tasks)
-- Shows Eric's active Linear tasks (In Progress, In Review, Todo).
-- =============================================================================
local LINEAR_FILTERS = { "ALL", "WIP", "REV", "TODO" }

local function load_linear_tasks()
  local api_key = read_env_var(FM_HOME .. "/.env", "LINEAR_API_KEY")
  if api_key == "" then return nil, "LINEAR_API_KEY missing in .env" end
  local query = '{"query":"{ issues(filter: { assignee: { email: { eq: \\"eric@terros.com\\" } }, state: { name: { in: [\\"In Progress\\", \\"In Review\\", \\"Todo\\"] } } }, first: 40, orderBy: updatedAt) { nodes { identifier title url priority state { name } assignee { name } } } }"}'
  local out, err = run_capture({
    "curl", "-sS", "--max-time", "8", "-X", "POST",
    "-H", "Authorization: " .. api_key,
    "-H", "Content-Type: application/json",
    "--data", query,
    "https://api.linear.app/graphql",
  })
  if not out or out == "" then return nil, err or "empty response" end
  local ok, data = pcall(rex.json.decode, out)
  if not ok or type(data) ~= "table" or not data.data or not data.data.issues then
    return nil, "invalid Linear response"
  end
  local nodes = data.data.issues.nodes or {}
  local order = { ["In Progress"] = 1, ["In Review"] = 2, ["Todo"] = 3 }
  local tag_map = { ["In Progress"] = "WIP", ["In Review"] = "REV", ["Todo"] = "TODO" }
  local items = {}
  for _, n in ipairs(nodes) do
    local sname = (n.state and n.state.name) or "Todo"
    table.insert(items, {
      id = tostring(n.identifier or "?"),
      title = tostring(n.title or ""),
      url = tostring(n.url or ""),
      state = sname,
      tag = tag_map[sname] or "TASK",
      rank = order[sname] or 9,
      prio = tonumber(n.priority) or 4,
      assignee = (n.assignee and n.assignee.name) or "",
    })
  end
  table.sort(items, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    local ap = a.prio == 0 and 5 or a.prio
    local bp = b.prio == 0 and 5 or b.prio
    if ap ~= bp then return ap < bp end
    return a.id > b.id
  end)
  return items, nil
end

local function task_badge(tag, sel)
  if sel then return S_SEL_BG(pad_right(tag, 4)) end
  if tag == "WIP" then return S_ACCENT(pad_right(tag, 4)) end
  if tag == "REV" then return S_AMBER(pad_right(tag, 4)) end
  return S_MUTED(pad_right(tag, 4))
end

local function filtered_tasks(blk)
  local all = blk.cache.tasks or {}
  local f = LINEAR_FILTERS[blk.state.filter_idx or 1] or "ALL"
  if f == "ALL" then return all, f end
  local out = {}
  for _, it in ipairs(all) do
    if it.tag == f then table.insert(out, it) end
  end
  return out, f
end

local b_tasks = rex.block_type{
  name = "com.firstmate.tasks",
  title = "Linear",
  description = "Active Linear Kotlin tasks (In Progress, In Review, Todo)",

  create = function(blk)
    blk.state.cursor = 1
    blk.state.filter_idx = 1
    blk.cache.tasks = {}
    blk.cache.err = nil
    blk.cache.loaded = false
    blk:set_title("Linear")
    local function refresh()
      local items, err = load_linear_tasks()
      if items then
        blk.cache.tasks = items
        blk.cache.err = nil
      else
        blk.cache.err = err
      end
      blk.cache.loaded = true
      local wip = 0
      for _, it in ipairs(blk.cache.tasks or {}) do
        if it.tag == "WIP" then wip = wip + 1 end
      end
      blk:set_title("Linear (" .. tostring(#(blk.cache.tasks or {})) .. ")")
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.15, refresh)
    blk:every(60, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 18 or h < 6 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local all = blk.cache.tasks or {}
    local wip, rev, todo = 0, 0, 0
    for _, it in ipairs(all) do
      if it.tag == "WIP" then wip = wip + 1
      elseif it.tag == "REV" then rev = rev + 1
      else todo = todo + 1 end
    end
    local items, f = filtered_tasks(blk)
    local n = #items
    local inner_w = math.max(8, w - 4)
    local card_h = math.max(4, h - 1)
    local hdr_r = blk.cache.loaded
      and (f ~= "ALL" and (f .. " " .. tostring(n)) or (tostring(wip) .. "w · " .. tostring(todo) .. "t"))
      or "loading"
    draw_box(frame, 1, 1, w, card_h, S_BORDER, "Linear · Kotlin", S_ACCENT, hdr_r)

    local max_rows = math.max(1, card_h - 2)
    if not blk.cache.loaded then
      frame:print(3, 2, S_MUTED(trunc("Loading Linear tasks…", inner_w)))
    elseif blk.cache.err and #all == 0 then
      frame:print(3, 2, S_AMBER(trunc(tostring(blk.cache.err), inner_w)))
    elseif n == 0 then
      frame:print(3, 2, S_MUTED(trunc("No " .. f .. " tasks.", inner_w)))
    else
      local cursor = math.max(1, math.min(blk.state.cursor or 1, n))
      blk.state.cursor = cursor
      local offset = cursor > max_rows and (cursor - max_rows) or 0
      for r = 1, math.min(max_rows, n - offset) do
        local idx = offset + r
        local it = items[idx]
        local ry = 1 + r
        local sel = (idx == cursor)
        local st_t = sel and S_SEL_BG or S_TEXT
        local st_m = sel and S_SEL_MUTED or S_MUTED
        if sel then frame:print(2, ry, S_SEL_BG(string.rep(" ", w - 2))) end
        local id_w = math.min(11, math.max(7, #it.id))
        local title_w = math.max(0, inner_w - 5 - id_w - 1)
        if title_w >= 4 then
          frame:print(3, ry, task_badge(it.tag, sel), st_t(" "), st_m(pad_right(it.id, id_w)), st_t(" "), st_t(trunc(it.title, title_w)))
        else
          frame:print(3, ry, task_badge(it.tag, sel), st_t(" "), st_t(trunc(it.id, math.max(4, inner_w - 5))))
        end
        frame:print(w - 1, ry, st_t(" "), S_BORDER("│"))
      end
    end
    draw_footer(frame, w, h, blk.cache.msg, { { "Enter", "open" }, { "f", f }, { "c", "copy" }, { "r", "sync" } })
  end,
}
b_tasks.keys["j"] = function(blk)
  local items = filtered_tasks(blk)
  if #items > 0 then blk.state.cursor = math.min(#items, (blk.state.cursor or 1) + 1); blk:redraw() end
end
b_tasks.keys["down"] = b_tasks.keys["j"]
b_tasks.keys["k"] = function(blk)
  local items = filtered_tasks(blk)
  if #items > 0 then blk.state.cursor = math.max(1, (blk.state.cursor or 1) - 1); blk:redraw() end
end
b_tasks.keys["up"] = b_tasks.keys["k"]
b_tasks.keys["f"] = function(blk)
  blk.state.filter_idx = ((blk.state.filter_idx or 1) % #LINEAR_FILTERS) + 1
  blk.state.cursor = 1
  blk:redraw()
end
b_tasks.keys["r"] = function(blk)
  set_msg(blk, "Syncing Linear…")
  blk:after(0.01, function() if blk.cache.refresh then blk.cache.refresh() end end)
end
b_tasks.keys["enter"] = function(blk)
  local items = filtered_tasks(blk)
  local it = items[blk.state.cursor or 1]
  if it and it.url ~= "" then
    local _, err = open_url(it.url)
    set_msg(blk, err and ("Open failed: " .. tostring(err)) or ("Opened " .. it.id))
  end
end
b_tasks.keys["o"] = b_tasks.keys["enter"]
b_tasks.keys["c"] = function(blk)
  local items = filtered_tasks(blk)
  local it = items[blk.state.cursor or 1]
  if it and it.url ~= "" then blk:copy(it.url); set_msg(blk, "Copied " .. it.id) end
end
b_tasks.keys["q"] = function(blk) blk:close() end
b_tasks.methods.refresh = function(blk) if blk.cache.refresh then blk.cache.refresh() end; return { ok = true } end

-- =============================================================================
-- 9. Floating Blood-Powered Modals (Telemetry, Worker Timeline, Disk Audit)
-- =============================================================================

local b_telemetry = rex.block_type{
  name = "com.firstmate.telemetry",
  title = "Telemetry",
  description = "7-day fleet velocity sparkline and per-repo merge throughput (fm-telemetry)",

  create = function(blk)
    blk.state.scroll = 0
    blk.cache.data = nil
    blk.cache.daily = nil
    blk.cache.err = nil
    local function refresh()
      local snap = load_cockpit_snapshot()
      blk.cache.daily = snap and snap.pulse and snap.pulse.daily_7d or nil
      if not file_exists(FM_TELEMETRY_BIN) then
        blk.cache.err = "fm-telemetry not installed at " .. FM_TELEMETRY_BIN
        blk:redraw()
        return
      end
      local out, err = run_capture({ FM_TELEMETRY_BIN, "--days", "7", "--json" })
      if not out or out == "" then
        blk.cache.err = err or "empty fm-telemetry output"
      else
        local ok, d = pcall(rex.json.decode, out)
        if ok and type(d) == "table" then
          blk.cache.data = d
          blk.cache.err = nil
        else
          blk.cache.err = "invalid JSON from fm-telemetry"
        end
      end
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.02, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 30 or h < 10 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local d = blk.cache.data
    local badge = d and (tostring(d.merged or 0) .. " merged / 7d") or (blk.cache.err and "ERROR" or "loading")
    draw_box(frame, 1, 1, w, h - 1, S_BORDER_ACT, "Fleet Telemetry (7d · Blood)", S_ACCENT, badge)

    local inner_w = math.max(12, w - 4)
    local lines = {}
    if blk.cache.err then
      table.insert(lines, { st = S_RED, txt = "Error: " .. tostring(blk.cache.err) })
    elseif not d then
      table.insert(lines, { st = S_MUTED, txt = "Running fm-telemetry…" })
    else
      local sp = make_sparkline(blk.cache.daily)
      if sp ~= "" then
        local nums = {}
        for _, v in ipairs(blk.cache.daily or {}) do table.insert(nums, tostring(v)) end
        table.insert(lines, { st = S_ACCENT, txt = "7d Merged Sparkline:  " .. sp .. "   [" .. table.concat(nums, ", ") .. "]" })
      end
      table.insert(lines, { st = S_TEXT, txt = string.format("Dispatched: %d (%d ships · %d scouts)   Merged: %d   Blocked: %d   Failed: %d",
        tonumber(d.dispatched) or 0, tonumber(d.ships) or 0, tonumber(d.scouts) or 0,
        tonumber(d.merged) or 0, tonumber(d.blocked) or 0, tonumber(d.failed) or 0) })
      local d2p = d.dispatch_to_pr or {}
      local p2m = d.pr_to_merge or {}
      local d2m = d.dispatch_to_merge or {}
      table.insert(lines, { st = S_MUTED, txt = string.format("Latency p50/p90:  disp→PR %s/%s  ·  PR→merge %s/%s  ·  total %s/%s",
        fmt_dur_s(d2p.p50_s), fmt_dur_s(d2p.p90_s),
        fmt_dur_s(p2m.p50_s), fmt_dur_s(p2m.p90_s),
        fmt_dur_s(d2m.p50_s), fmt_dur_s(d2m.p90_s)) })
      table.insert(lines, { st = S_MUTED, txt = "" })
      table.insert(lines, { st = S_BOLD, txt = "By Project (7d)" })
      for _, p in ipairs(d.projects or {}) do
        table.insert(lines, { st = S_TEXT, txt = string.format("  %-14s  disp %-4d  merged %-4d  p50 total %s",
          tostring(p.name or "-"), tonumber(p.dispatched) or 0, tonumber(p.merged) or 0, fmt_dur_s(p.p50_d2m_s)) })
      end
      if type(d.models) == "table" and #d.models > 0 then
        table.insert(lines, { st = S_MUTED, txt = "" })
        table.insert(lines, { st = S_BOLD, txt = "By Model (7d)" })
        for _, m in ipairs(d.models) do
          table.insert(lines, { st = S_TEXT, txt = string.format("  %-22s  disp %-4d  merged %-4d  p50 total %s",
            tostring(m.name or "-"), tonumber(m.dispatched) or 0, tonumber(m.merged) or 0, fmt_dur_s(m.p50_d2m_s)) })
        end
      end
    end

    local max_rows = math.max(1, h - 3)
    local sc = math.max(0, math.min(blk.state.scroll or 0, math.max(0, #lines - max_rows)))
    blk.state.scroll = sc
    for r = 1, math.min(max_rows, #lines - sc) do
      local ln = lines[sc + r]
      frame:print(3, 1 + r, ln.st(trunc(ln.txt, inner_w)))
    end
    draw_footer(frame, w, h, blk.cache.msg, { { "j/k", "scroll" }, { "r", "refresh" }, { "Esc/q", "close" } })
  end,
}
b_telemetry.keys["j"] = function(blk) blk.state.scroll = (blk.state.scroll or 0) + 1; blk:redraw() end
b_telemetry.keys["down"] = b_telemetry.keys["j"]
b_telemetry.keys["k"] = function(blk) blk.state.scroll = math.max(0, (blk.state.scroll or 0) - 1); blk:redraw() end
b_telemetry.keys["up"] = b_telemetry.keys["k"]
b_telemetry.keys["r"] = function(blk) set_msg(blk, "Refreshing…"); blk:after(0.01, function() if blk.cache.refresh then blk.cache.refresh() end end) end
b_telemetry.keys["esc"] = function(blk) blk:close() end
b_telemetry.keys["q"] = function(blk) blk:close() end

local b_worker_log = rex.block_type{
  name = "com.firstmate.worker_log",
  title = "Worker Timeline",
  description = "Worker metadata and ANSI-stripped status timeline (fm-worker-log)",

  create = function(blk)
    blk.state.scroll = 0
    blk.cache.task_id = (blk.options and blk.options.task_id) or ""
    blk.cache.data = nil
    blk.cache.err = nil
    local function refresh()
      if blk.cache.task_id == "" then blk.cache.err = "missing task_id"; blk:redraw(); return end
      if not file_exists(FM_WORKER_LOG_BIN) then blk.cache.err = "fm-worker-log not installed"; blk:redraw(); return end
      local out, err = run_capture({ FM_WORKER_LOG_BIN, "--home", FM_HOME, blk.cache.task_id })
      if not out or out == "" then
        blk.cache.err = err or "empty output"
      else
        local ok, d = pcall(rex.json.decode, out)
        if ok and type(d) == "table" then blk.cache.data = d; blk.cache.err = nil else blk.cache.err = "invalid JSON" end
      end
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.02, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 30 or h < 10 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local d = blk.cache.data
    local badge = d and (tostring(d.total_events or 0) .. " events") or (blk.cache.err and "ERROR" or "loading")
    draw_box(frame, 1, 1, w, h - 1, S_BORDER_ACT, "Worker: " .. tostring(blk.cache.task_id), S_ACCENT, badge)

    local inner_w = math.max(12, w - 4)
    local lines = {}
    if blk.cache.err then
      table.insert(lines, { st = S_RED, txt = "Error: " .. tostring(blk.cache.err) })
    elseif not d then
      table.insert(lines, { st = S_MUTED, txt = "Loading worker timeline…" })
    else
      table.insert(lines, { st = S_TEXT, txt = string.format("Role: %s   Model: %s/%s   Mode: %s",
        tostring(d.kind or "-"), tostring(d.model or d.harness or "-"), tostring(d.effort or "-"), tostring(d.mode or "-")) })
      if d.project and d.project ~= "" then table.insert(lines, { st = S_MUTED, txt = "Project:  " .. tostring(d.project) }) end
      if d.worktree and d.worktree ~= "" then table.insert(lines, { st = S_MUTED, txt = "Worktree: " .. tostring(d.worktree) }) end
      if d.pr and d.pr ~= "" then table.insert(lines, { st = S_ACCENT, txt = "PR:       " .. tostring(d.pr) }) end
      if d.linear_url and d.linear_url ~= "" then table.insert(lines, { st = S_ACCENT, txt = "Linear:   " .. tostring(d.linear_url) }) end
      table.insert(lines, { st = S_MUTED, txt = "" })
      table.insert(lines, { st = S_BOLD, txt = "Recent Status Timeline" })
      local evs = d.events or {}
      if #evs == 0 then
        table.insert(lines, { st = S_MUTED, txt = "  (no status events recorded yet)" })
      else
        for i = #evs, 1, -1 do
          table.insert(lines, { st = S_TEXT, txt = "  " .. tostring(evs[i]) })
        end
      end
    end

    local max_rows = math.max(1, h - 3)
    local sc = math.max(0, math.min(blk.state.scroll or 0, math.max(0, #lines - max_rows)))
    blk.state.scroll = sc
    for r = 1, math.min(max_rows, #lines - sc) do
      local ln = lines[sc + r]
      frame:print(3, 1 + r, ln.st(trunc(ln.txt, inner_w)))
    end
    draw_footer(frame, w, h, blk.cache.msg, { { "j/k", "scroll" }, { "o", "open link" }, { "r", "refresh" }, { "Esc/q", "close" } })
  end,
}
b_worker_log.keys["j"] = function(blk) blk.state.scroll = (blk.state.scroll or 0) + 1; blk:redraw() end
b_worker_log.keys["down"] = b_worker_log.keys["j"]
b_worker_log.keys["k"] = function(blk) blk.state.scroll = math.max(0, (blk.state.scroll or 0) - 1); blk:redraw() end
b_worker_log.keys["up"] = b_worker_log.keys["k"]
b_worker_log.keys["o"] = function(blk)
  local d = blk.cache.data
  if not d then return end
  local u = (d.pr and d.pr ~= "" and d.pr) or (d.linear_url and d.linear_url ~= "" and d.linear_url) or ""
  if u ~= "" then
    local _, err = open_url(u)
    set_msg(blk, err and ("Open failed: " .. tostring(err)) or "Opened link")
  end
end
b_worker_log.keys["r"] = function(blk) set_msg(blk, "Refreshing…"); blk:after(0.01, function() if blk.cache.refresh then blk.cache.refresh() end end) end
b_worker_log.keys["esc"] = function(blk) blk:close() end
b_worker_log.keys["q"] = function(blk) blk:close() end

local b_disk_audit = rex.block_type{
  name = "com.firstmate.disk_audit",
  title = "Disk Audit",
  description = "Disk usage breakdown across caches and worktrees (fm-disk-audit)",

  create = function(blk)
    blk.cache.data = nil
    blk.cache.err = nil
    blk.cache.free_gb = disk_free_gb()
    local function refresh()
      blk.cache.free_gb = disk_free_gb()
      if not file_exists(FM_DISK_AUDIT_BIN) then blk.cache.err = "fm-disk-audit not installed"; blk:redraw(); return end
      local out, err = run_capture({ FM_DISK_AUDIT_BIN, "--user-home", HOME, "--home", FM_HOME })
      if not out or out == "" then
        blk.cache.err = err or "empty output"
      else
        local ok, d = pcall(rex.json.decode, out)
        if ok and type(d) == "table" then blk.cache.data = d; blk.cache.err = nil else blk.cache.err = "invalid JSON" end
      end
      blk:redraw()
    end
    blk.cache.refresh = refresh
    blk:after(0.02, refresh)
  end,

  draw = function(blk, frame)
    local w, h = frame.width, frame.height
    if w < 30 or h < 10 then return end
    if blk.cache.msg and blk.cache.msg_until and rex.time.monotonic() > blk.cache.msg_until then blk.cache.msg = nil end

    local d = blk.cache.data
    local badge = tostring(blk.cache.free_gb or 0) .. "G free"
    draw_box(frame, 1, 1, w, h - 1, S_BORDER_ACT, "Disk & Cache Breakdown (Blood)", S_ACCENT, badge)

    local inner_w = math.max(12, w - 4)
    local y = 2
    if blk.cache.err then
      frame:print(3, y, S_RED(trunc("Error: " .. tostring(blk.cache.err), inner_w)))
    elseif not d then
      frame:print(3, y, S_MUTED("Scanning caches & worktrees…"))
    else
      local tot_gb = (tonumber(d.total_mb) or 0) / 1024
      local pr_gb = (tonumber(d.prunable_mb) or 0) / 1024
      frame:print(3, y, S_TEXT(trunc(string.format("Tracked total: %.1f GB   ·   Cache/transcripts: %.1f GB   ·   Disk free: %d GB", tot_gb, pr_gb, blk.cache.free_gb or 0), inner_w)))
      y = y + 2
      local items = d.items or {}
      local max_mb = 1
      for _, it in ipairs(items) do
        local m = tonumber(it.mb) or 0
        if m > max_mb then max_mb = m end
      end
      local bar_w = math.max(8, math.min(24, inner_w - 38))
      for _, it in ipairs(items) do
        if y >= h - 1 then break end
        local mb = tonumber(it.mb) or 0
        local filled = math.max(0, math.min(bar_w, math.floor((mb * bar_w) / max_mb + 0.5)))
        local bar = string.rep("█", filled) .. string.rep("░", bar_w - filled)
        local sz = mb >= 1024 and string.format("%5.1fG", mb / 1024) or string.format("%5dM", mb)
        local tag = it.prunable and "cache" or "keep "
        local st_bar = it.prunable and S_AMBER or S_ACCENT
        frame:print(3, y,
          S_TEXT(pad_right(tostring(it.name or ""), 21)),
          S_TEXT(" "),
          st_bar(bar),
          S_TEXT(" "),
          S_BOLD(sz),
          S_TEXT(" "),
          S_MUTED(tag)
        )
        y = y + 1
      end
    end
    draw_footer(frame, w, h, blk.cache.msg, { { "p", "prune safe caches" }, { "r", "refresh" }, { "Esc/q", "close" } })
  end,
}
b_disk_audit.keys["p"] = function(blk)
  set_msg(blk, "Pruning pnpm/npm & stale Gradle build-cache…")
  blk:after(0.02, function()
    run_capture({
      "/bin/sh", "-c",
      "rm -rf '" .. HOME .. "/.cache/pnpm' '" .. HOME .. "/.npm/_cacache' 2>/dev/null; " ..
      "find '" .. HOME .. "/.gradle/caches/build-cache-1' -type f -mmin +1440 -delete 2>/dev/null; true"
    })
    if blk.cache.refresh then blk.cache.refresh() end
    set_msg(blk, "Safe caches pruned")
  end)
end
b_disk_audit.keys["r"] = function(blk) set_msg(blk, "Scanning…"); blk:after(0.01, function() if blk.cache.refresh then blk.cache.refresh() end end) end
b_disk_audit.keys["esc"] = function(blk) blk:close() end
b_disk_audit.keys["q"] = function(blk) blk:close() end
