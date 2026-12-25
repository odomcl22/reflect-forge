#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/tests
export CLANG_MODULE_CACHE_PATH="${TMPDIR:-/tmp}/ReflectModules"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
function compile_reflect_test() {
  local name=$1
  shift
  swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$CLANG_MODULE_CACHE_PATH" "$@" "Tests/$name.swift" -o "build/tests/$name"
}
if [[ "${1:-}" == "--freefall" ]]; then
  compile_reflect_test FreefallDiscovery Sources/ForgeMCP.swift
  exec build/tests/FreefallDiscovery
fi
if [[ "${1:-}" == "--game-window" ]]; then
  ./build.command --game-qa
  exec "./build/GameWindowQA.app/Contents/MacOS/Reflect Forge"
fi
if [[ "${1:-}" == "--game" || "${1:-}" == "--browser-check" || "${1:-}" == "--small-game" || "${1:-}" == "--replay-small" || "${1:-}" == "--recover-game" ]]; then
  swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$CLANG_MODULE_CACHE_PATH" -D GAME_CHECK_TESTS Sources/GameCheck.swift Tests/GameCheckTests.swift -o build/tests/game-check
  if [[ "$1" == "--browser-check" ]]; then
    if [[ $# == 2 ]]; then exec build/tests/game-check --check "$2"; fi
    exec build/tests/game-check
  fi
  if [[ "$1" == "--replay-small" ]]; then
    if [[ $# != 3 ]]; then echo 'Use --replay-small ORIGINAL_TRIAL FRESH_OUTPUT'; exit 2; fi
    compile_reflect_test TrialWorkspace Sources/Workspace.swift
    exec node Tests/LiveGame.cjs "$@"
  fi
  if [[ "$1" == "--small-game" || "$1" == "--recover-game" ]]; then
    if [[ ($# != 3 && $# != 5) || ("$2" != mlx && "$2" != gguf) ]]; then
      echo "Use $1 mlx|gguf FRESH_OUTPUT [PYTHON_OR_LLAMA_SERVER MODEL_PATH]"
      exit 2
    fi
    compile_reflect_test SmallTransport -whole-module-optimization Sources/Models.swift Sources/MLX.swift Sources/GGUF.swift
    if [[ "$1" == "--recover-game" ]]; then
      compile_reflect_test RecoveryWorkspace Sources/Workspace.swift
      exec node Tests/RecoverGame.cjs "${@:2}"
    fi
    compile_reflect_test TrialWorkspace Sources/Workspace.swift
    exec node Tests/LiveGame.cjs "$@"
  fi
  if [[ $# -lt 2 || $# -gt 5 ]]; then echo 'Use --game FRESH_OUTPUT [BONSAI_ROOT] [VERSION] [CAPPED_0.5_TRIAL]'; exit 2; fi
  compile_reflect_test BonsaiTransport Sources/Models.swift
  compile_reflect_test TrialWorkspace Sources/Workspace.swift
  exec node Tests/LiveGame.cjs "${@:2}"
fi
if [[ "${1:-}" == "--page" || "${1:-}" == "--steps" ]]; then
  swiftc -swift-version 5 -whole-module-optimization -target arm64-apple-macosx14.0 -module-cache-path "$CLANG_MODULE_CACHE_PATH" Sources/Models.swift Sources/MLX.swift Sources/GGUF.swift Tests/PageTransport.swift -o build/tests/page-model
  if [[ "$1" == "--steps" ]]; then exec node Tests/LiveSteps.cjs; fi
  exec node Tests/LivePage.cjs "${2:-mlx}"
fi
if [[ "${1:-}" == "--mlx" ]]; then
  if [[ $# -lt 3 || $# -gt 4 ]]; then echo "Use --mlx /path/to/python /path/to/base [/path/to/adapter]"; exit 2; fi
  compile_reflect_test MLXTests Sources/Models.swift Sources/MLX.swift
  exec build/tests/MLXTests "${@:2}"
fi
if [[ "${1:-}" == "--train" ]]; then
  if [[ $# -ne 5 ]]; then echo "Use --train /path/to/soup /path/to/base /path/to/data.jsonl /path/to/runs"; exit 2; fi
  compile_reflect_test LiveTraining Sources/Training.swift
  exec build/tests/LiveTraining "${@:2}"
fi
node --check UI/app.js
node --check UI/abilities.js
node --check UI/registry.js
node --check UI/computer.js
node Tests/computerCommands.test.cjs
node Tests/abilities.test.cjs
node Tests/voiceSettings.test.cjs
compile_reflect_test DictationLibraryTests Sources/DictationRecorder.swift Sources/DictationLibrary.swift
build/tests/DictationLibraryTests
compile_reflect_test DesktopTests Sources/DesktopAbility.swift
build/tests/DesktopTests
compile_reflect_test MCPTests Sources/ForgeMCP.swift
build/tests/MCPTests
compile_reflect_test ComputerSessionTests Sources/ComputerSession.swift
build/tests/ComputerSessionTests
compile_reflect_test WindowPreviewTests Sources/WindowPreview.swift
build/tests/WindowPreviewTests
compile_reflect_test AbilityHostTests Sources/AbilityHost.swift Sources/ForgeMCP.swift Sources/DesktopAbility.swift Sources/WindowPreview.swift Sources/ComputerSession.swift
build/tests/AbilityHostTests
node --check UI/voice.js
node Tests/voice.test.cjs
compile_reflect_test DictationRecorderTests Sources/DictationRecorder.swift
build/tests/DictationRecorderTests
node --check UI/skills.js
node --check UI/art.js
node Tests/agent.test.cjs
node --check UI/runs.js
node Tests/continuation.test.cjs
node Tests/game.test.cjs
node --check Tests/RecoverGame.cjs
compile_reflect_test RecoveryWorkspace Sources/Workspace.swift
node Tests/FlowExampleTests.cjs
node --check UI/studio.js
node Tests/flows.test.cjs
compile_reflect_test TrainingTests Sources/Training.swift
build/tests/TrainingTests
compile_reflect_test WorkspaceTests Sources/Workspace.swift
build/tests/WorkspaceTests
compile_reflect_test ForgeProfileTests Sources/ForgeProfile.swift
build/tests/ForgeProfileTests
compile_reflect_test BonsaiTests Sources/Models.swift
build/tests/BonsaiTests
compile_reflect_test ModelTests Sources/Models.swift
if [[ "${1:-}" == "--offline" ]]; then build/tests/ModelTests --cli-only
else build/tests/ModelTests; fi
compile_reflect_test GGUFTests Sources/Models.swift Sources/GGUF.swift
if [[ "${1:-}" == "--live" ]]; then build/tests/GGUFTests "$2" "$3"
else build/tests/GGUFTests; fi
if [[ "${1:-}" == "--window" ]]; then
  ./build.command --qa
  "./build/ForgeQA.app/Contents/MacOS/Reflect Forge"
fi
