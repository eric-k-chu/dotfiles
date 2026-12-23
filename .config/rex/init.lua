-- Show Quota: floating popup with the current model quota (quota-axi).
-- Open from the command palette ("Show Quota"). Press any key to close.
-- Keep this file identical on every host: the app may run one host's action while the popup runs on another.
rex.action{
  name        = "show_quota",
  title       = "Show Quota",
  description = "Pop up current model quota (quota-axi)",
  keywords    = "quota usage limits",
  run = function(ctx, args)
    local layer, err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id  = ctx.window_id,
      bounds     = { 0.08, 0.08, 0.84, 0.7 },
      focus      = true,
      layout     = rex.layout.block{
        flavor  = "com.superlogical.terminal.shell",
        label   = "quota",
        -- Run through the host's own interactive login shell (zsh on the Mac, bash on Linux) so the
        -- shell setup loads nvm and provider keys such as OPENROUTER_API_KEY.
        options = { command = { "/bin/sh", "-c",
          "exec \"${SHELL:-/bin/sh}\" -lic \"$HOME/.config/rex/quota-view.sh\"" } },
      },
    }
    if err ~= nil then error(err, 0) end
    return layer
  end,
}

-- Register native Firstmate Rex Block Plugin (com.firstmate.deck).
rex.plugin{ name = "firstmate", module = "firstmate_block" }

-- Firstmate Fleet Deck: floating native Rex block overlay.
rex.action{
  name        = "firstmate_deck",
  title       = "Firstmate Fleet Deck",
  description = "Floating native Firstmate block (Quota, Needs You, Fleet, In Review)",
  keywords    = "firstmate fleet workers prs deck",
  run = function(ctx, args)
    local layer, err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id  = ctx.window_id,
      bounds     = { 0.05, 0.06, 0.90, 0.86 },
      focus      = true,
      layout     = rex.layout.block{
        flavor  = "com.firstmate.deck",
        label   = "Firstmate",
        options = { chat_block = ctx.block_id or "" },
      },
    }
    if err ~= nil then error(err, 0) end
    return layer
  end,
}

-- Firstmate Fleet Pane: docked right split native Rex block.
rex.action{
  name        = "firstmate_pane",
  title       = "Firstmate Fleet Pane",
  description = "Docked right split native Firstmate block",
  keywords    = "firstmate fleet pane split dashboard",
  run = function(ctx, args)
    local split, err = rex.session.new_split{
      session_id = ctx.session_id,
      direction  = "horizontal",
      side       = "after",
      ratio      = 0.62,
      focus      = true,
      layout     = rex.layout.block{
        flavor  = "com.firstmate.deck",
        label   = "Firstmate",
        options = { chat_block = ctx.block_id or "" },
      },
    }
    if err ~= nil then error(err, 0) end
    return split
  end,
}

-- Firstmate Cockpit: 3-column Infinitary layout around the focused chat pane:
--   Left:   Fleet (top) + In Review (bottom)
--   Center: Firstmate Chat
--   Right:  Needs You (top) + Quota (bottom)
rex.action{
  name        = "firstmate_cockpit",
  title       = "Firstmate Cockpit",
  description = "3-column Firstmate layout around center chat (Fleet/In Review left, Needs You/Quota right)",
  keywords    = "firstmate cockpit layout fleet review needs quota",
  run = function(ctx, args)
    local chat_blk = ctx.block_id or ""
    -- Left column: Fleet (top) + In Review (middle) + Pulse (bottom) (20% width)
    local left, err1 = rex.session.new_split{
      session_id = ctx.session_id,
      anchor_id  = chat_blk ~= "" and chat_blk or nil,
      direction  = "horizontal",
      side       = "before",
      ratio      = 0.20,
      focus      = false,
      layout     = rex.layout.vertical(
        0.26,
        rex.layout.block{ flavor = "com.firstmate.fleet", label = "Fleet" },
        rex.layout.vertical(
          0.38,
          rex.layout.block{ flavor = "com.firstmate.review", label = "In Review" },
          rex.layout.block{ flavor = "com.firstmate.pulse", label = "Pulse" }
        )
      ),
    }
    if err1 ~= nil then error(err1, 0) end

    -- Right column: Needs You (top) + Quota (middle) + System Health (bottom)
    local right, err2 = rex.session.new_split{
      session_id = ctx.session_id,
      anchor_id  = chat_blk ~= "" and chat_blk or nil,
      direction  = "horizontal",
      side       = "after",
      ratio      = 0.75,
      focus      = false,
      layout     = rex.layout.vertical(
        0.36,
        rex.layout.block{ flavor = "com.firstmate.needs", label = "Needs You", options = { chat_block = chat_blk } },
        rex.layout.vertical(
          0.58,
          rex.layout.block{ flavor = "com.firstmate.quota", label = "Quota" },
          rex.layout.block{ flavor = "com.firstmate.health", label = "System" }
        )
      ),
    }
    if err2 ~= nil then error(err2, 0) end
    return { left = left, right = right }
  end,
}

-- Firstmate Decision Modal: centered floating native Rex modal for reading long choices.
rex.action{
  name        = "firstmate_decision",
  title       = "Firstmate Decision",
  description = "Open a floating Firstmate decision modal for an item",
  keywords    = "firstmate decision modal",
  args = {
    item_id    = "string",
    chat_block = "string",
  },
  run = function(ctx, args)
    local layer, err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id  = ctx.window_id,
      bounds     = { 0.12, 0.10, 0.76, 0.76 },
      focus      = true,
      layout     = rex.layout.block{
        flavor  = "com.firstmate.decision",
        label   = args.item_id or "Decision",
        options = {
          item_id    = args.item_id or "",
          chat_block = (args.chat_block and args.chat_block ~= "") and args.chat_block or (ctx.block_id or ""),
        },
      },
    }
    if err ~= nil then error(err, 0) end
    return layer
  end,
}

-- Firstmate PR Inspector Modal: centered floating modal for PR checks & reviewers.
rex.action{
  name        = "firstmate_pr_inspect",
  title       = "Firstmate PR Inspector",
  description = "Inspect PR CI checks and reviewer status in a floating modal",
  keywords    = "firstmate pr inspect checks reviewers",
  args = {
    repo   = "string",
    number = "string",
  },
  run = function(ctx, args)
    local layer, err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id  = ctx.window_id,
      bounds     = { 0.10, 0.08, 0.80, 0.80 },
      focus      = true,
      layout     = rex.layout.block{
        flavor  = "com.firstmate.pr_inspect",
        label   = "PR #" .. tostring(args.number or ""),
        options = {
          repo   = args.repo or "",
          number = args.number or "",
        },
      },
    }
    if err ~= nil then error(err, 0) end
    return layer
  end,
}

-- Firstmate Open File: open a report/diff/eval file in Rex's native Viewer block.
rex.action{
  name        = "firstmate_open_file",
  title       = "Firstmate Open File",
  description = "Open a file in a floating Rex Viewer block",
  keywords    = "firstmate viewer report file",
  args = {
    path = "string",
  },
  run = function(ctx, args)
    local layer, err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id  = ctx.window_id,
      bounds     = { 0.08, 0.06, 0.84, 0.86 },
      focus      = true,
      layout     = rex.layout.block{
        flavor  = "com.superlogical.viewer.file",
        label   = "viewer",
        options = { path = args.path },
      },
    }
    if err ~= nil then error(err, 0) end
    return layer
  end,
}

-- ── Firstmate Custom UI helpers (rex.ui.pick / rex.ui.input) ──────────────
local function fm_env_or(name, fallback)
  local v = os.getenv(name)
  if v and v ~= "" then return v end
  return fallback
end

local function fm_file_exists(path)
  local f = io.open(path, "r")
  if f then f:close(); return true end
  return false
end

local function fm_read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function fm_paths()
  local home = fm_env_or("HOME", "")
  local cfg = {}
  local lpath = home .. "/.config/rex/local.lua"
  if fm_file_exists(lpath) then
    local ok, t = pcall(dofile, lpath)
    if ok and type(t) == "table" then cfg = t end
  end
  local fm_home = fm_env_or("FM_HOME", cfg.fm_home or (home .. "/firstmate"))
  local is_linux = fm_file_exists("/proc/stat")
  local rex_bin = fm_file_exists("/usr/bin/rex") and "/usr/bin/rex"
    or (fm_file_exists("/opt/homebrew/bin/rex") and "/opt/homebrew/bin/rex" or "rex")
  local open_bin = fm_file_exists("/usr/bin/rex-open") and "/usr/bin/rex-open"
    or (fm_file_exists("/opt/homebrew/bin/rex-open") and "/opt/homebrew/bin/rex-open"
    or (is_linux and "xdg-open" or "open"))
  return {
    fm_home   = fm_home,
    state_dir = fm_home .. "/state",
    needs     = fm_home .. "/state/.deck-needs.json",
    inbox_sh  = fm_home .. "/bin/fm-inbox.sh",
    rex_bin   = rex_bin,
    open_bin  = open_bin,
  }
end

local function fm_exec(argv)
  local res, err = rex.exec(argv)
  if err ~= nil then return nil, tostring(err) end
  if type(res) == "table" then
    return res.stdout or "", res.exit_code == 0 and nil or (res.stderr or ("exit " .. tostring(res.exit_code)))
  end
  return tostring(res or ""), nil
end

local function fm_remove_need(needs_path, id)
  local raw = fm_read_file(needs_path)
  if not raw or raw == "" then return false end
  local ok, arr = pcall(rex.json.decode, raw)
  if not ok or type(arr) ~= "table" then return false end
  local kept = rex.json.array()
  for _, e in ipairs(arr) do
    if tostring(e.id or "") ~= tostring(id) then
      kept[#kept + 1] = e
    end
  end
  local wf = io.open(needs_path, "w")
  if not wf then return false end
  wf:write(rex.json.encode(kept))
  wf:close()
  return true
end

-- Firstmate: Respond to Needs You (command palette / alt+cmd+n / Enter in Needs You block)
rex.action{
  name        = "firstmate_respond",
  title       = "Firstmate: Respond to Needs You…",
  description = "Pick an open Needs You card and answer it from the Rex command palette",
  keywords    = "firstmate needs you respond approve decision visual",
  args = {
    item_id = "string",
  },
  run = function(ctx, args)
    local p = fm_paths()
    local raw = fm_read_file(p.needs)
    local cards = {}
    if raw and raw ~= "" then
      local ok, arr = pcall(rex.json.decode, raw)
      if ok and type(arr) == "table" then cards = arr end
    end

    if #cards == 0 then
      local msg = rex.ui.input{
        title       = "Needs You is clear — send a note to Firstmate?",
        placeholder = "Optional note or ticket ID (Esc to cancel)",
        confirm     = "Send to Firstmate",
      }
      if msg == nil or msg == "" then return end
      fm_exec({ p.inbox_sh, "note", "--", "[rex-ask] " .. msg })
      return { sent = msg }
    end

    local card = nil
    local want_id = args and args.item_id and tostring(args.item_id) or ""
    if want_id ~= "" then
      for _, c in ipairs(cards) do
        if tostring(c.id or "item") == want_id then card = c; break end
      end
    end
    if not card then
      card = cards[1]
      if #cards > 1 then
        local items = {}
        for _, c in ipairs(cards) do
          items[#items + 1] = {
            id       = tostring(c.id or "item"),
            title    = tostring(c.summary or c.id or "Decision"),
            subtitle = tostring(c.id or ""),
            detail   = tostring(c.kind or "decision"),
            icon     = "star",
          }
        end
        local picked = rex.ui.pick{
          title       = "Firstmate: Needs You",
          placeholder = "Filter open items…",
          items       = items,
        }
        if picked == nil then return end
        for _, c in ipairs(cards) do
          if tostring(c.id or "item") == picked then card = c; break end
        end
      end
    end

    local opts = {}
    if type(card.options) == "table" and #card.options > 0 then
      for i, opt in ipairs(card.options) do
        opts[#opts + 1] = {
          id       = "opt:" .. tostring(i),
          title    = tostring(opt),
          subtitle = "Option " .. tostring(i),
          icon     = "star",
        }
      end
    else
      opts[#opts + 1] = { id = "approve", title = "Approve / proceed", icon = "star" }
    end
    if card.url and tostring(card.url) ~= "" then
      opts[#opts + 1] = {
        id       = "__url__",
        title    = "Open link in browser",
        subtitle = tostring(card.url),
        icon     = "link",
      }
    end
    opts[#opts + 1] = { id = "__dismiss__", title = "Dismiss card (no message)", icon = "gear" }

    local ans = rex.ui.pick{
      title       = tostring(card.summary or card.id or "Respond"),
      placeholder = "Choose an option or type a custom reply…",
      items       = opts,
      allow_other = true,
    }
    if ans == nil then return end

    if type(ans) == "table" and ans.text then
      local text = tostring(ans.text)
      if text == "" then return end
      fm_exec({ p.inbox_sh, "note", "--", string.format("[deck-reply] %s: %s", tostring(card.id), text) })
      fm_remove_need(p.needs, card.id)
      return { id = card.id, reply = text }
    elseif ans == "__url__" then
      fm_exec({ p.open_bin, tostring(card.url) })
      return { opened = card.url }
    elseif ans == "__dismiss__" then
      fm_remove_need(p.needs, card.id)
      return { dismissed = card.id }
    elseif ans == "approve" then
      fm_exec({ p.inbox_sh, "note", "--", string.format("[deck-action] approved %s: %s", tostring(card.id), tostring(card.summary or "")) })
      fm_remove_need(p.needs, card.id)
      return { id = card.id, approved = true }
    else
      local idx = tonumber(tostring(ans):match("^opt:(%d+)$"))
      if idx and type(card.options) == "table" and card.options[idx] then
        local choice = tostring(card.options[idx])
        fm_exec({ p.inbox_sh, "note", "--", string.format("[deck-choice] %s: option %d (%s)", tostring(card.id), idx, choice) })
        fm_remove_need(p.needs, card.id)
        return { id = card.id, option = idx, choice = choice }
      end
    end
  end,
}

-- Firstmate: Fleet Workers jumper & actions (command palette / alt+cmd+f)
rex.action{
  name        = "firstmate_fleet_jump",
  title       = "Firstmate: Fleet Workers…",
  description = "Pick a live Firstmate worker to focus its pane, open its PR, or send a note",
  keywords    = "firstmate fleet workers jump focus pr",
  run = function(ctx, args)
    local p = fm_paths()
    local listing = fm_exec({ "/bin/sh", "-c", "ls -1 " .. p.state_dir .. "/*.meta 2>/dev/null" }) or ""
    local workers = {}
    local by_id = {}
    for path in listing:gmatch("[^\r\n]+") do
      local id = path:match("([^/]+)%.meta$")
      local raw = fm_read_file(path)
      if id and raw then
        local kv = {}
        for line in raw:gmatch("[^\r\n]+") do
          local k, v = line:match("^([%w_%-]+)=(.*)$")
          if k then kv[k] = v end
        end
        local status_raw = fm_read_file(p.state_dir .. "/" .. id .. ".status") or ""
        local last_status = ""
        for sline in status_raw:gmatch("[^\r\n]+") do
          if sline ~= "" then last_status = sline end
        end
        local w = {
          id      = id,
          window  = kv.window or "",
          block   = (kv.window or ""):match(":([^:]+)$") or kv.window or "",
          pr      = kv.pr or "",
          project = kv.project or "",
          harness = kv.harness or "",
          model   = kv.model or "",
          status  = last_status,
        }
        by_id[id] = w
        local detail = w.model ~= "" and (w.harness .. "/" .. w.model) or w.harness
        workers[#workers + 1] = {
          id       = id,
          title    = id,
          subtitle = w.status ~= "" and w.status or w.project,
          detail   = detail,
          icon     = "terminal",
        }
      end
    end

    if #workers == 0 then
      local msg = rex.ui.input{
        title       = "No active Firstmate workers — dispatch a task?",
        placeholder = "Ticket ID or task description (Esc to cancel)",
        confirm     = "Send to Firstmate",
      }
      if msg == nil or msg == "" then return end
      fm_exec({ p.inbox_sh, "note", "--", "[rex-ask] " .. msg })
      return { sent = msg }
    end

    local wid = rex.ui.pick{
      title       = "Firstmate: Fleet Workers",
      placeholder = "Filter workers…",
      items       = workers,
    }
    if wid == nil then return end
    local w = by_id[wid]
    if not w then return end

    local acts = {}
    if w.block ~= "" then
      acts[#acts + 1] = { id = "focus", title = "Focus worker pane", subtitle = w.block, icon = "terminal" }
    end
    if w.pr ~= "" then
      acts[#acts + 1] = { id = "pr", title = "Open PR in browser", subtitle = w.pr, icon = "link" }
    end
    acts[#acts + 1] = { id = "note", title = "Send note to Firstmate about " .. wid, icon = "document" }

    local act = rex.ui.pick{
      title = wid,
      items = acts,
    }
    if act == nil then return end

    if act == "focus" then
      fm_exec({ p.rex_bin, "block", "focus", w.block })
      return { focused = w.block }
    elseif act == "pr" then
      fm_exec({ p.open_bin, w.pr })
      return { opened = w.pr }
    elseif act == "note" then
      local msg = rex.ui.input{
        title       = "Note about " .. wid,
        placeholder = "Instruction or question for Firstmate…",
        confirm     = "Send",
      }
      if msg == nil or msg == "" then return end
      fm_exec({ p.inbox_sh, "note", "--", string.format("[rex-ask] (%s) %s", wid, msg) })
      return { sent = msg }
    end
  end,
}

-- Firstmate: Quick Ask / Dispatch (command palette / alt+cmd+a)
rex.action{
  name        = "firstmate_ask",
  title       = "Firstmate: Quick Ask / Dispatch…",
  description = "Send a quick instruction, question, or ticket ID to Firstmate from anywhere",
  keywords    = "firstmate ask dispatch ticket prompt",
  run = function(ctx, args)
    local p = fm_paths()
    local msg = rex.ui.input{
      title       = "Send to Firstmate",
      placeholder = "Ticket ID, question, or instruction…",
      confirm     = "Send to Firstmate",
    }
    if msg == nil or msg == "" then return end
    fm_exec({ p.inbox_sh, "note", "--", "[rex-ask] " .. msg })
    return { sent = msg }
  end,
}

rex.bind("alt+cmd+n", "firstmate_respond")
rex.bind("alt+cmd+f", "firstmate_fleet_jump")
rex.bind("alt+cmd+a", "firstmate_ask")
