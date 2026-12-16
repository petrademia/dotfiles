#!/bin/bash
set -euo pipefail

echo "==> Applying macOS defaults"

# Close System Settings to prevent it from overriding your changes
osascript -e 'tell application "System Settings" to quit' 2>/dev/null || true

# Clear default dock icons
if command -v dockutil >/dev/null 2>&1; then
  echo "--> Clearing Dock icons via dockutil"
  dockutil --remove all >/dev/null 2>&1 || true
fi

# ==========================================
# Dock
# ==========================================
echo "--> Configuring Dock"
defaults write com.apple.dock autohide -bool true
defaults write com.apple.dock tilesize -int 48
defaults write com.apple.dock magnification -bool true
defaults write com.apple.dock largesize -int 128
# No recent-apps section; keep Spaces in a fixed order
defaults write com.apple.dock show-recents -bool false
defaults write com.apple.dock mru-spaces -bool false

# ==========================================
# Finder & Files
# ==========================================
echo "--> Configuring Finder"
defaults write com.apple.finder ShowStatusBar -bool true
defaults write com.apple.finder ShowPathbar -bool true
defaults write com.apple.finder FXPreferredViewStyle -string "Nlsv"
defaults write com.apple.finder CreateDesktop -bool false
defaults write NSGlobalDomain AppleShowAllExtensions -bool true

# Show hidden files (dotfiles); the Finder restart at the end of this script applies it
defaults write com.apple.finder AppleShowAllFiles -bool true

# New Finder windows open to Home
defaults write com.apple.finder NewWindowTarget -string "PfHm"
defaults write com.apple.finder NewWindowTargetPath -string "file://${HOME}/"

# Search the current folder by default (not "This Mac")
defaults write com.apple.finder FXDefaultSearchScope -string "SCcf"

# Less nagging when renaming extensions
defaults write com.apple.finder FXEnableExtensionChangeWarning -bool false

# Folders first when sorting by name
defaults write com.apple.finder _FXSortFoldersFirst -bool true

# No .DS_Store on network shares and USB drives
defaults write com.apple.desktopservices DSDontWriteNetworkStores -bool true
defaults write com.apple.desktopservices DSDontWriteUSBStores -bool true

# Per-folder views live in .DS_Store and override FXPreferredViewStyle.
# Clear them under $HOME only (never system-wide) so list view actually sticks.
# Leave /Applications alone - icon view there is intentional/common.
echo "--> Clearing Finder per-folder view memory (.DS_Store in your visible folders)"
# A bare `find $HOME` walks millions of files (Library, caches, toolchains, node_modules, repos), which
# looks like a hang and makes macOS ask for access to Documents, Downloads and Desktop one by one.
# Finder only keeps view memory for folders you browse, so skip the hidden and tool directories.
# (-delete implies -depth, which disables -prune, so remove with -exec.)
find "$HOME" -maxdepth 4 -type d \( -name '.*' -o -name Library -o -name node_modules \) \
  -not -path "$HOME" -prune -o -name .DS_Store -type f -exec rm -f {} + 2>/dev/null || true
# Special locations (iCloud / Recents) keep separate icon-biased settings
defaults delete com.apple.finder ICloudViewSettings 2>/dev/null || true
defaults delete com.apple.finder SearchRecentsViewSettings 2>/dev/null || true

# ==========================================
# Save / Print dialogs & iCloud docs
# ==========================================
echo "--> Configuring save/print defaults"
# Save to disk (not iCloud) by default
defaults write NSGlobalDomain NSDocumentSaveNewDocumentsToCloud -bool false
# Expand save and print panels by default
defaults write NSGlobalDomain NSNavPanelExpandedStateForSaveMode -bool true
defaults write NSGlobalDomain NSNavPanelExpandedStateForSaveMode2 -bool true
defaults write NSGlobalDomain PMPrintingExpandedStateForPrint -bool true
defaults write NSGlobalDomain PMPrintingExpandedStateForPrint2 -bool true

# ==========================================
# Menu Bar
# ==========================================
echo "--> Configuring Menu Bar"
# Auto-hide menu bar
defaults write NSGlobalDomain _HIHideMenuBar -bool true

# Battery icon + percentage (Ventura+; percentage is per-host on modern macOS)
defaults write com.apple.controlcenter "NSStatusItem Visible Battery" -bool true
defaults write com.apple.controlcenter "NSStatusItem Visible WiFi" -bool true
defaults -currentHost write com.apple.controlcenter BatteryShowPercentage -bool true

# ==========================================
# Keyboard
# ==========================================
echo "--> Configuring Keyboard"
# Fast repeat rates
defaults write -g KeyRepeat -int 1
defaults write -g InitialKeyRepeat -int 10

# Disable smart quotes and dashes
defaults write NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled -bool false
defaults write NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool false
# No auto-capitalization, double-space periods or auto-correct (they rewrite commands and identifiers)
defaults write NSGlobalDomain NSAutomaticCapitalizationEnabled -bool false
defaults write NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled -bool false
defaults write NSGlobalDomain NSAutomaticSpellingCorrectionEnabled -bool false

# ==========================================
# Trackpad (Updated for Modern macOS)
# ==========================================
echo "--> Configuring Trackpad"
# Tap to click (Global + Bluetooth driver + Multitouch driver)
defaults write NSGlobalDomain com.apple.mouse.tapBehavior -int 1
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool true
defaults write com.apple.AppleMultitouchTrackpad Clicking -bool true

# Three-finger drag (Accessibility + Bluetooth driver + Multitouch driver)
defaults write com.apple.accessibility.TrackpadThreeFingerDrag -bool true
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerDrag -bool true
defaults write com.apple.AppleMultitouchTrackpad TrackpadThreeFingerDrag -bool true

# ==========================================
# Screenshots
# ==========================================
echo "--> Configuring Screenshots"
mkdir -p ~/Screenshots
defaults write com.apple.screencapture location ~/Screenshots
defaults write com.apple.screencapture type -string "png"
defaults write com.apple.screencapture disable-shadow -bool true

# ==========================================
# Login Items
# ==========================================
echo "--> Configuring login items"

# Keep this list intentionally small: only apps that provide ongoing background
# services or input/window-management behavior should start with macOS.
add_login_item() {
  local app_name="$1"
  local app_path=""
  local candidate

  for candidate in "/Applications/${app_name}.app" "$HOME/Applications/${app_name}.app"; do
    if [ -d "$candidate" ]; then
      app_path="$candidate"
      break
    fi
  done

  if [ -z "$app_path" ]; then
    echo "    skipping $app_name (not installed)"
    return 0
  fi

  if osascript - "$app_name" "$app_path" <<'APPLESCRIPT'
on run argv
  tell application "System Events"
    set itemName to item 1 of argv
    set itemPath to item 2 of argv
    if not (exists login item itemName) then
      make login item at end with properties {name:itemName, path:itemPath, hidden:false}
    end if
  end tell
end run
APPLESCRIPT
  then
    echo "    ensured $app_name"
  else
    echo "    warning: could not configure $app_name (allow System Events access if prompted)"
  fi
}

for app in "1Password" "Rectangle" "MonitorControl" "Scroll Reverser" "Google Drive" "OneDrive" "Deskflow" "Alfred 5" "Raycast"; do
  add_login_item "$app"
done

# ==========================================
# Reset & Apply
# ==========================================
echo "--> Restarting affected system services..."

# Flush the system preference caching daemon first
killall cfprefsd

# Restart UI elements
killall Dock
killall Finder

# Restart Control Center to pick up the battery percentage change
killall ControlCenter 2>/dev/null || true

echo "==> macOS defaults applied successfully!"
