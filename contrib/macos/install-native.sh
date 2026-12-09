#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODEODX_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
NODEODX_NATIVE_ROOT="${NODEODX_NATIVE_ROOT:-${HOME}/Library/Application Support/NodeODX}"
ODX_DIR="${ODX_DIR:-${NODEODX_NATIVE_ROOT}/ODX}"
ODX_REPOSITORY="${ODX_REPOSITORY:-https://github.com/leNeo/ODX.git}"
ODX_BRANCH="${ODX_BRANCH:-codex/apple-silicon-coreml}"

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    echo "This installer requires an Apple Silicon Mac." >&2
    exit 1
fi

if ! command -v brew >/dev/null 2>&1; then
    echo "Homebrew is required: https://brew.sh/" >&2
    exit 1
fi

# Number of non-efficiency cores (Apple Silicon may have several such levels,
# e.g. M5 Max: 6 "Super" + 12 "Performance" cores and no efficiency cores).
fast_core_count() {
    local levels i name count total=0 unnamed=0
    levels="$(sysctl -n hw.nperflevels 2>/dev/null || echo 0)"
    for ((i = 0; i < levels; i++)); do
        name="$(sysctl -n "hw.perflevel${i}.name" 2>/dev/null || true)"
        count="$(sysctl -n "hw.perflevel${i}.physicalcpu" 2>/dev/null || echo 0)"
        [[ -n "${name}" ]] || unnamed=1
        [[ "${name}" == "Efficiency" ]] || total=$((total + count))
    done
    if [[ "${unnamed}" -eq 1 ]]; then
        total="$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || echo 0)"
    fi
    if [[ "${total}" -gt 0 ]]; then
        echo "${total}"
    else
        sysctl -n hw.physicalcpu 2>/dev/null || sysctl -n hw.ncpu
    fi
}

performance_cores="$(fast_core_count)"

brew_formulas=(
    boost
    cgal
    cmake
    eigen
    gdal
    libomp
    node
    p7zip
    python@3.12
    suite-sparse
    tbb
)

for formula in "${brew_formulas[@]}"; do
    if ! brew list --versions "${formula}" >/dev/null 2>&1; then
        echo "Missing required Homebrew formula: ${formula}" >&2
        echo "Install it manually before running this script (Homebrew is kept read-only here)." >&2
        exit 1
    fi
done

mkdir -p "$(dirname "${ODX_DIR}")"

if [[ -d "${ODX_DIR}/.git" ]] &&
    ! git -C "${ODX_DIR}" fsck --connectivity-only --no-progress >/dev/null 2>&1; then
    corrupt_odx_dir="${ODX_DIR}.corrupt.$(date +%Y%m%d-%H%M%S)"
    echo "The ODX Git repository is corrupt. Preserving it at:" >&2
    echo "  ${corrupt_odx_dir}" >&2
    mv "${ODX_DIR}" "${corrupt_odx_dir}"
fi

if [[ -e "${ODX_DIR}" && ! -d "${ODX_DIR}/.git" ]]; then
    echo "Cannot install ODX because this path already exists and is not a Git repository:" >&2
    echo "  ${ODX_DIR}" >&2
    exit 1
fi

if [[ ! -d "${ODX_DIR}/.git" ]]; then
    git clone --branch "${ODX_BRANCH}" "${ODX_REPOSITORY}" "${ODX_DIR}"
fi

(
    cd "${ODX_DIR}"
    git fetch origin "${ODX_BRANCH}"
    git switch "${ODX_BRANCH}"
    # --autostash: des fichiers (ex: SuperBuild/CMakeLists.txt) peuvent être
    # modifiés localement ; on les met de côté le temps du pull puis on les
    # réapplique, au lieu d'avorter la mise à jour.
    git pull --ff-only --autostash origin "${ODX_BRANCH}"
    ODX_BREW_CHECK_ONLY=1 bash configure_macos.sh install "${performance_cores}"
)

odx_python="${ODX_DIR}/venv/bin/python3"
densify_point_cloud="${ODX_DIR}/SuperBuild/install/bin/OpenMVS/DensifyPointCloud"

if [[ ! -x "${odx_python}" || ! -x "${densify_point_cloud}" ]]; then
    echo "ODX installation did not produce all required native files." >&2
    echo "Missing or non-executable:" >&2
    [[ -x "${odx_python}" ]] || echo "  ${odx_python}" >&2
    [[ -x "${densify_point_cloud}" ]] || echo "  ${densify_point_cloud}" >&2
    exit 1
fi

(
    cd "${NODEODX_DIR}"
    npm install --omit=dev
    mkdir -p data tmp
)

cat <<EOF
NodeODX is ready.

Start it with:
  contrib/macos/run-native.sh

Register this processing node in WebODM:
  hostname: host.docker.internal
  port: 3000
EOF
