#!/usr/bin/env bash

set -euo pipefail

# Screenshots of every feature, in Carbon dark and light, from a demo library.
#
# Builds the debug app, runs a renamed copy of it (a separate executable name is
# a separate preferences domain: no bookmarks into the real library, no Last.fm
# session) against a crates folder of its own under .build/, seeds that library
# from a music folder, and lets installDemoTourIfRequested in AppDelegate walk
# the features. The app plays audio and opens windows while it runs; leave the
# Mac alone for about four minutes.
#
#   scripts/screenshot-tour.sh <music folder> [output folder]
#
# CRATEDIGGER_SEED_CRATES may hold JSON {"Crate": ["folder name prefix", ...]}
# to file albums into crates; anything unmatched lands in the Prep Crate.
# CRATEDIGGER_SHOWCASE picks the album the tour plays and features, by title or
# artist prefix; it is also seeded as the most played and best rated.
#
# CRATEDIGGER_TOUR_THEMES=all (or a comma list of theme ids) adds the main
# window, the compact player and the mini player in every other theme, dark and
# light, under <output>/themes/<id>/; CRATEDIGGER_TOUR_SKIP_FEATURES=1 takes only
# those. CRATEDIGGER_TOUR_ONLY takes only the feature shots whose names start with
# one of a comma list ("29,30"; 29 and up are the 2.4 features). The themes installed on this Mac (CRATEDIGGER_USER_THEMES, default
# ~/Library/Application Support/CrateDigger/Themes) are copied into the demo
# library, which is where a debug build with its own crates folder reads them.
# Shots come from the window server, so the terminal needs Screen Recording;
# CRATEDIGGER_TOUR_RENDER=1 falls back to rendering the view tree, which drops
# grain and the shell materials.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MUSIC_DIR="${1:?usage: scripts/screenshot-tour.sh <music folder> [output folder]}"
OUT_DIR="${2:-${ROOT_DIR}/docs/screenshots}"
DEMO_LIBRARY="${ROOT_DIR}/.build/demo-library"
DOMAIN="CrateDiggerDemo"

[[ -d "${MUSIC_DIR}" ]] || { echo "error: no folder at ${MUSIC_DIR}" >&2; exit 1; }
# Both may be relative to the caller's folder, which the cd below leaves.
MUSIC_DIR="$(cd "${MUSIC_DIR}" && pwd)"
[[ "${OUT_DIR}" == /* ]] || OUT_DIR="${PWD}/${OUT_DIR}"

cd "${ROOT_DIR}"
swift build || { echo "error: swift build failed" >&2; exit 1; }
BIN_DIR="$(swift build --show-bin-path)"
cp "${BIN_DIR}/CrateDiggerApp" "${BIN_DIR}/${DOMAIN}"

# A fresh demo library and preferences every run, marked as past onboarding so
# no first-run sheet covers the tour.
USER_THEMES="${CRATEDIGGER_USER_THEMES:-${HOME}/Library/Application Support/CrateDigger/Themes}"
if [[ -n "${CRATEDIGGER_TOUR_SKIP_FEATURES:-}" ]]; then
  rm -rf "${DEMO_LIBRARY}" "${OUT_DIR}/themes" "${OUT_DIR}/DONE.txt"
else
  rm -rf "${DEMO_LIBRARY}" "${OUT_DIR}/dark" "${OUT_DIR}/light" "${OUT_DIR}/themes" "${OUT_DIR}/DONE.txt"
fi
mkdir -p "${OUT_DIR}" "${DEMO_LIBRARY}/Themes" "${DEMO_LIBRARY}/home"
if [[ -d "${USER_THEMES}" ]]; then
  find "${USER_THEMES}" -mindepth 1 -maxdepth 1 -name '*.cdtheme' -exec cp -R {} "${DEMO_LIBRARY}/Themes/" \;
  echo "Copied $(find "${DEMO_LIBRARY}/Themes" -mindepth 1 -maxdepth 1 -name '*.cdtheme' | wc -l | tr -d ' ') installed themes into the demo library"
fi
defaults delete "${DOMAIN}" >/dev/null 2>&1 || true
MARKETING="$(sed -n 's/.*static let marketing = "\(.*\)".*/\1/p' Sources/CrateDiggerApp/AppVersion.swift)"
defaults write "${DOMAIN}" cratedigger.onboarding.completed -bool true
defaults write "${DOMAIN}" cratedigger.onboarding.tourSeen -bool true
defaults write "${DOMAIN}" cratedigger.onboarding.whatsNewVersion -string "${MARKETING}"

# The made-up iPod is refused without a home folder of the run's own.
CFFIXED_USER_HOME="${DEMO_LIBRARY}/home" \
CRATEDIGGER_CRATES_DIR="${DEMO_LIBRARY}" \
CRATEDIGGER_SEED="${MUSIC_DIR}" \
CRATEDIGGER_SEED_CRATES="${CRATEDIGGER_SEED_CRATES:-{\}}" \
CRATEDIGGER_TOUR="${OUT_DIR}" \
CRATEDIGGER_TOUR_THEMES="${CRATEDIGGER_TOUR_THEMES:-}" \
CRATEDIGGER_TOUR_ONLY="${CRATEDIGGER_TOUR_ONLY:-}" \
  "${BIN_DIR}/${DOMAIN}"

[[ -f "${OUT_DIR}/DONE.txt" ]] || { echo "error: the tour did not finish; look for [tour] lines in Console" >&2; exit 1; }
rm -f "${OUT_DIR}/DONE.txt"
echo "Wrote $(find "${OUT_DIR}/dark" "${OUT_DIR}/light" "${OUT_DIR}/themes" -name '*.png' 2>/dev/null | wc -l | tr -d ' ') screenshots to ${OUT_DIR}"
