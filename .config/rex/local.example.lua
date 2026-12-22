-- Copy to ~/.config/rex/local.lua (gitignored) and customize per machine.
return {
  -- GitHub repos shown in the "In Review" block (open PRs authored by @me on fm/* branches).
  repos = { "owner/repo-a", "owner/repo-b" },
  -- GitHub repos whose `main` branch CI is shown in the "Pulse" block.
  pulse_repos = { "owner/repo-a" },
  -- Optional Sentry org/project for unresolved prod issues in "Pulse" (uses SENTRY_AUTH_TOKEN in $FM_HOME/.env).
  sentry_org = "",
  sentry_project = "",
  -- Optional extra Claude config dirs passed via QUOTA_AXI_CLAUDE_PROFILES.
  claude_profiles = {},
}
