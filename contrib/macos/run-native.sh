#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODEODX_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
NODEODX_NATIVE_ROOT="${NODEODX_NATIVE_ROOT:-${HOME}/Library/Application Support/NodeODX}"
ODX_DIR="${ODX_DIR:-${NODEODX_NATIVE_ROOT}/ODX}"
NODEODX_PORT="${NODEODX_PORT:-3000}"
NODEODX_TOKEN="${NODEODX_TOKEN:-}"

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    echo "This launcher requires an Apple Silicon Mac." >&2
    exit 1
fi

odx_python=""
for candidate in \
    "${ODX_DIR}/venv/bin/python3" \
    "${ODX_DIR}/venv/bin/python"
do
    if [[ -x "${candidate}" ]]; then
        odx_python="${candidate}"
        break
    fi
done

densify_point_cloud="${ODX_DIR}/SuperBuild/install/bin/OpenMVS/DensifyPointCloud"

if [[ \
    ! -x "${ODX_DIR}/run.sh" ||
    -z "${odx_python}" ||
    ! -x "${densify_point_cloud}" \
]]; then
    echo "The native ODX installation is incomplete in ${ODX_DIR}." >&2
    echo "Expected:" >&2
    echo "  ${ODX_DIR}/venv/bin/python3" >&2
    echo "  ${densify_point_cloud}" >&2
    echo "Run contrib/macos/install-native.sh first." >&2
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

export OMP_NUM_THREADS="${OMP_NUM_THREADS:-${performance_cores}}"
export OPENBLAS_NUM_THREADS="${OPENBLAS_NUM_THREADS:-${performance_cores}}"
export VECLIB_MAXIMUM_THREADS="${VECLIB_MAXIMUM_THREADS:-${performance_cores}}"
export OMP_PROC_BIND="${OMP_PROC_BIND:-spread}"
export OMP_PLACES="${OMP_PLACES:-cores}"

export ODX_COREML_COMPUTE_UNITS="${ODX_COREML_COMPUTE_UNITS:-ALL}"
export ODX_COREML_CACHE_DIR="${ODX_COREML_CACHE_DIR:-${ODX_DIR}/storage/models/coreml-cache}"

mkdir -p \
    "${NODEODX_DIR}/data" \
    "${NODEODX_DIR}/tmp" \
    "${ODX_COREML_CACHE_DIR}"

cd "${NODEODX_DIR}"

# Re-install node dependencies when package.json changed since the last
# install (e.g. after a git pull that added or removed a dependency).
if [[ ! -f node_modules/.package-lock.json || package.json -nt node_modules/.package-lock.json ]]; then
    echo "Installing NodeODX dependencies..."
    npm install --omit=dev
fi

arguments=(
    index.js
    --odx_path "${ODX_DIR}"
    --port "${NODEODX_PORT}"
    --parallel_queue_processing 1
    --max_concurrency "${performance_cores}"
)

if [[ -n "${NODEODX_TOKEN}" ]]; then
    arguments+=(--token "${NODEODX_TOKEN}")
fi

exec node "${arguments[@]}"
