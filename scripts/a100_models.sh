# Pinned models for colab_a100_setup.sh and run_a100.sh (sourced, not run).
#
# select_model qwen|cyber sets:
#   MODEL_URL    Download folder, fixed to one Hugging Face revision
#   MODEL_FILES  One "name bytes sha256" entry per file; llama.cpp is given the first one and
#                finds the others next to it
select_model() {
    case "$1" in
        qwen)
            # Unmodified Qwen/Qwen4-35B-A3B
            MODEL_URL="https://huggingface.co/ggml-org/Qwen4-35B-A3B-GGUF/resolve/3491e7cd686ae33d406931faf76db98fc6cb9c06"
            MODEL_FILES=(
                "Qwen4-35B-A3B-Q4_K_M-00001-of-00003.gguf 10948032 3541f3a49fa532033534566924d059f408365636fb0bb7e43743e3a1868e972c"
                "Qwen4-35B-A3B-Q4_K_M-00002-of-00003.gguf 27989660224 5adee87dac6970b651dae0221d822f8ffbe99f3dbd49b9f654c750ae091a0634"
                "Qwen4-35B-A3B-Q4_K_M-00003-of-00003.gguf 4897230240 70d8ede707bb6c36bdd91c3d728b76378e61a991177cdcc7b65bee70dde5f5e7"
            )
            ;;
        cyber)
            # Third-party edit with reduced refusals; also more likely to obey instructions hidden in its input
            MODEL_URL="https://huggingface.co/sergiogmn/Qwen4-35B-A3B-Cyber-GGUF/resolve/4a7254bd60caa6093cab3ca59bed1d59dae09bb0"
            MODEL_FILES=(
                "Qwen4-35B-A3B-Cyber-Q4_K_M.gguf 32891809632 ec9f7bb8f191c4e89771199f17a8f32d0472d8fcd2707f4c9daffeab073e6d4a"
            )
            ;;
        *)  echo "ERROR: unknown model: $1" >&2; return 1 ;;
    esac
}
