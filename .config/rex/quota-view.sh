#!/bin/bash
# Providers shown in the Show Quota popup, in display order.
PROVIDERS="claude,codex,agy,openrouter"

# Add newest nvm node bin and Homebrew paths if present.
NVM_NODE_BIN="$(ls -d "$HOME/.nvm/versions/node"/*/bin 2>/dev/null | sort -V | tail -1)"
export PATH="${NVM_NODE_BIN:+$NVM_NODE_BIN:}/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"

quota-axi --json --provider "$PROVIDERS" 2>/dev/null | python3 -I "$HOME/.config/rex/quota-view.py"
echo
read -n1 -s -p 'Press any key to close'
