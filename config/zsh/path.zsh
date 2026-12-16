[ -x /opt/homebrew/bin/brew ] && eval "$(/opt/homebrew/bin/brew shellenv)"
command -v fnm >/dev/null 2>&1 && eval "$(fnm env --use-on-cd)"
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
[ -s "$HOME/.sdkman/bin/sdkman-init.sh" ] && . "$HOME/.sdkman/bin/sdkman-init.sh"

# Brew keg-only formulas
export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
export PATH="/opt/homebrew/opt/llvm/bin:$PATH"
export PATH="/opt/homebrew/opt/libpq/bin:$PATH"   # psql, pg_dump (keg-only)
# JAVA_HOME / java-use come from java.zsh (written by bootstrap/java-macos.sh)

export PATH="$HOME/.local/bin:$PATH"
# <bits/stdc++.h> shim for Apple clang (config/cpp/include/bits, linked by install.sh). It defers to GCC's real header.
export CPLUS_INCLUDE_PATH="$HOME/.local/include${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"
[ -d "$HOME/fvm/bin" ] && export PATH="$HOME/fvm/bin:$PATH"   # fvm (WSL/Linux installer)
