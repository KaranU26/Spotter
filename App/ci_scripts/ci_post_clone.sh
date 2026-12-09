#!/bin/bash
# Xcode Cloud runs this right after cloning. The Xcode project isn't committed (App/project.yml is the source of
# truth, see .gitignore), so generate it before Xcode Cloud looks for App/Lift.xcodeproj.
set -euo pipefail

brew install xcodegen
cd "$CI_PRIMARY_REPOSITORY_PATH/App"
xcodegen generate
