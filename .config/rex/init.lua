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
