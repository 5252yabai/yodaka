#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --explicit-target-dependency-import-check error --skip testAppKit
