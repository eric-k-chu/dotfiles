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

-- Firstmate Cockpit: 3-column 25-50-25 layout around the focused chat pane:
--   Left (25%):   Fleet + In Review + Linear
--   Center (50%): Firstmate Chat
--   Right (25%):  Needs You + Pulse + Quota + System
rex.action{
  name        = "firstmate_cockpit",
  title       = "Firstmate Cockpit",
  description = "3-column 25-50-25 Firstmate layout (Fleet/Review/Linear left, Needs You/Pulse/Quota/System right)",
  keywords    = "firstmate cockpit layout fleet review linear tasks needs pulse quota",
  run = function(ctx, args)
    local chat_blk = ctx.block_id or ""
    -- Left column (25% width): Fleet + In Review + Linear
    local left, err1 = rex.session.new_split{
      session_id = ctx.session_id,
      anchor_id  = chat_blk ~= "" and chat_blk or nil,
      direction  = "horizontal",
      side       = "before",
      ratio      = 0.25,
      focus      = false,
      layout     = rex.layout.vertical(
        0.28,
        rex.layout.block{ flavor = "com.firstmate.fleet", label = "Fleet" },
        rex.layout.vertical(
          0.44,
          rex.layout.block{ flavor = "com.firstmate.review", label = "In Review" },
          rex.layout.block{ flavor = "com.firstmate.tasks", label = "Linear" }
        )
      ),
    }
    if err1 ~= nil then error(err1, 0) end

    -- Right column (25% width: 0.667 of remaining 75% = 50% chat, 25% right): Needs You + Pulse + Quota + System
    local right, err2 = rex.session.new_split{
      session_id = ctx.session_id,
      anchor_id  = chat_blk ~= "" and chat_blk or nil,
      direction  = "horizontal",
      side       = "after",
      ratio      = 0.667,
      focus      = false,
      layout     = rex.layout.vertical(
        0.26,
        rex.layout.block{ flavor = "com.firstmate.needs", label = "Needs You", options = { chat_block = chat_blk } },
        rex.layout.vertical(
          0.38,
          rex.layout.block{ flavor = "com.firstmate.pulse", label = "Pulse" },
          rex.layout.vertical(
            0.58,
            rex.layout.block{ flavor = "com.firstmate.quota", label = "Quota" },
            rex.layout.block{ flavor = "com.firstmate.health", label = "System" }
          )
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

-- Firstmate Telemetry Modal: 7-day velocity sparkline, repo & model throughput.
rex.action{
  name        = "firstmate_telemetry",
  title       = "Firstmate Telemetry",
  description = "Inspect 7-day fleet velocity, sparkline, and per-repo merge throughput",
  keywords    = "firstmate telemetry velocity sparkline metrics",
  run = function(ctx)
    local layer, err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id  = ctx.window_id,
      bounds     = { 0.10, 0.08, 0.80, 0.80 },
      focus      = true,
      layout     = rex.layout.block{
        flavor = "com.firstmate.telemetry",
        label  = "Telemetry",
      },
    }
    if err ~= nil then error(err, 0) end
    return layer
  end,
}

-- Firstmate Worker Timeline / Log Modal: ANSI-stripped status timeline for a worker.
rex.action{
  name        = "firstmate_worker_log",
  title       = "Firstmate Worker Timeline",
  description = "Inspect a worker's metadata, links, and recent status timeline",
  keywords    = "firstmate worker log timeline status",
  args = {
    task_id = "string",
  },
  run = function(ctx, args)
    local layer, err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id  = ctx.window_id,
      bounds     = { 0.10, 0.08, 0.80, 0.80 },
      focus      = true,
      layout     = rex.layout.block{
        flavor  = "com.firstmate.worker_log",
        label   = tostring(args.task_id or "Worker"),
        options = { task_id = args.task_id or "" },
      },
    }
    if err ~= nil then error(err, 0) end
    return layer
  end,
}

-- Firstmate Disk & Cache Audit Modal: live breakdown with one-key safe cache prune.
rex.action{
  name        = "firstmate_disk_audit",
  title       = "Firstmate Disk Audit",
  description = "Inspect disk usage across Gradle, Treehouse, projects, and caches",
  keywords    = "firstmate disk audit cache prune",
  run = function(ctx)
    local layer, err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id  = ctx.window_id,
      bounds     = { 0.12, 0.10, 0.76, 0.76 },
      focus      = true,
      layout     = rex.layout.block{
        flavor = "com.firstmate.disk_audit",
        label  = "Disk Audit",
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
