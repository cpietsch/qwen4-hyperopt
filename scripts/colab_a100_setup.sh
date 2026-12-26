#!/usr/bin/env bash
# Linux/CUDA setup for the A100: verified source, build, GPU tests, checksummed model download.
#
# Runs as a normal user and installs nothing on the system. If a tool is missing it says so
# and stops. Everything is written below WORK_DIR.
#
# Usage: ./scripts/colab_a100_setup.sh
#   WORK_DIR    Where llama.cpp/ and models/ go (default: this repository; on Colab: /content)
#   CUDA_ARCH   CUDA architectures to build (default: 80 = A100; H100 is 90)
#   JOBS        Parallel build jobs (default: all cores; lower it if the compiler runs out of memory)
#   SKIP_TESTS  1 = do not run the GPU correctness tests
#   SKIP_MODEL  1 = do not download the 33 GB model
#   REAPPLY / ALLOW_UNVERIFIED  See scripts/prepare_llama_src.sh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${WORK_DIR:-$ROOT_DIR}"
LLAMA_DIR="${LLAMA_DIR:-$WORK_DIR/llama.cpp}"
MODEL_DIR="${MODEL_DIR:-$WORK_DIR/models}"
CUDA_ARCH="${CUDA_ARCH:-80}"
JOBS="${JOBS:-$(nproc)}"

# Pinned model: change all four together.
MODEL_FILE="${MODEL_FILE:-Qwen4-35B-A3B-Cyber-Q4_K_M.gguf}"
MODEL_URL="${MODEL_URL:-https://huggingface.co/sergiogmn/Qwen4-35B-A3B-Cyber-GGUF/resolve/4a7254bd60caa6093cab3ca59bed1d59dae09bb0/$MODEL_FILE}"
MODEL_SHA256="${MODEL_SHA256:-ec9f7bb8f191c4e89771199f17a8f32d0472d8fcd2707f4c9daffeab073e6d4a}"
MODEL_BYTES="${MODEL_BYTES:-32891809632}"

die() { echo "ERROR: $*" >&2; exit 1; }

gpu=0
echo "=== [1/5] Checking tools ==="
if [ "$(id -u)" = 0 ]; then
    echo "WARNING: running as root. This script does not need it; prefer a normal user outside Colab." >&2
fi
missing=()
for t in git cmake ninja c++ nvcc curl sha256sum; do
    command -v "$t" >/dev/null || missing+=("$t")
done
if [ "${#missing[@]}" -gt 0 ]; then
    die "missing tools: ${missing[*]}
  Debian/Ubuntu: sudo apt-get install git cmake ninja-build g++ curl
  nvcc: install the NVIDIA CUDA Toolkit and add its bin directory to PATH"
fi
if command -v nvidia-smi >/dev/null && nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv; then
    gpu=1
else
    echo "WARNING: no working NVIDIA driver (nvidia-smi). The build can succeed, but the GPU will not be usable." >&2
fi

echo "=== [2/5] Preparing verified source ==="
"$ROOT_DIR/scripts/prepare_llama_src.sh" "$LLAMA_DIR"

echo "=== [3/5] Building (CUDA_ARCH=$CUDA_ARCH, $JOBS jobs) ==="
# LLAMA_USE_PREBUILT_UI=OFF: otherwise the build downloads a web UI that is not pinned here.
cmake -S "$LLAMA_DIR" -B "$LLAMA_DIR/build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DGGML_CUDA=ON \
    -DCMAKE_CUDA_ARCHITECTURES="$CUDA_ARCH" \
    -DGGML_NATIVE=ON \
    -DGGML_CUDA_FA_ALL_QUANTS=ON \
    -DLLAMA_USE_PREBUILT_UI=OFF \
    -DLLAMA_BUILD_TESTS=ON
cmake --build "$LLAMA_DIR/build" -j"$JOBS" \
    --target llama-cli llama-bench llama-server llama-speculative-simple test-backend-ops

echo "=== [4/5] GPU correctness tests ==="
# The repository has no A100 results for this llama.cpp base, so check the changed kernels here:
# test-backend-ops compares GPU results with the CPU and fails on a mismatch.
if [ "${SKIP_TESTS:-0}" = 1 ]; then
    echo "Skipped (SKIP_TESTS=1)."
elif [ "$gpu" = 0 ]; then
    echo "WARNING: skipped, no usable GPU." >&2
else
    gpu_test() {
        echo "--- $*"
        "$LLAMA_DIR/build/bin/test-backend-ops" test -b CUDA0 "$@" > "$LLAMA_DIR/build/gpu-tests.log" 2>&1 || {
            tail -n 40 "$LLAMA_DIR/build/gpu-tests.log" >&2
            die "GPU test failed: $*. Model output could be wrong, so setup stopped here."
        }
        tail -n 3 "$LLAMA_DIR/build/gpu-tests.log"
    }
    for op in TOP_K LIGHTNING_INDEXER GATED_DELTA_NET FLASH_ATTN_EXT; do
        gpu_test -o "$op"
    done
    for op in MUL_MAT MUL_MAT_ID; do
        gpu_test -o "$op" -p "type_a=q4_K"
        gpu_test -o "$op" -p "type_a=q8_0"
    done
fi

echo "=== [5/5] Model ==="
if [ "${SKIP_MODEL:-0}" = 1 ]; then
    echo "Skipped (SKIP_MODEL=1)."
else
    mkdir -p "$MODEL_DIR"
    model="$MODEL_DIR/$MODEL_FILE"
    file="$model"
    if [ ! -f "$model" ]; then
        file="$model.part"
        have=0
        if [ -f "$file" ]; then have="$(stat -c %s "$file")"; fi
        free_kb="$(df -Pk "$MODEL_DIR" | awk 'NR==2 {print $4}')"
        if [ $(( (MODEL_BYTES - have) / 1024 )) -gt "$free_kb" ]; then
            die "not enough free disk space in $MODEL_DIR for the model"
        fi
        if [ "$have" -lt "$MODEL_BYTES" ]; then
            echo "Downloading $MODEL_FILE (resumes if interrupted) ..."
            curl -fL --proto '=https' --retry 5 -C - -o "$file" "$MODEL_URL"
        fi
    fi
    echo "Verifying checksum ..."
    if ! echo "$MODEL_SHA256  $file" | sha256sum -c --quiet -; then
        die "checksum mismatch: do not use $file. Delete it and run this script again."
    fi
    [ "$file" = "$model" ] || mv "$file" "$model"
    echo "Model verified: $model"
fi

echo "=== Done. Next: ./scripts/run_a100.sh cli ==="
