# shellcheck shell=bash
# Python with uv
# https://docs.astral.sh/uv/reference/environment/
# Uncomment defaults to use them on every machine, or set them in ~/.bashrc.d/local.sh for this one; values already set
# take precedence. install-uv.sh and `uv tool install` use ~/.local/bin, which .bashrc already adds to PATH; if you use
# uv's own installer instead, run it with
# UV_NO_MODIFY_PATH=1 so it leaves .bashrc alone.
# export UV_PYTHON_PREFERENCE=${UV_PYTHON_PREFERENCE:-managed}  # managed, only-managed, system, only-system
# export UV_PYTHON_DOWNLOADS=${UV_PYTHON_DOWNLOADS:-automatic}  # automatic, manual, never
# export UV_LINK_MODE=${UV_LINK_MODE:-copy}  # quiets hardlink warnings across filesystems

# The first Tab after uv or uvx loads its completion (see 00-completion.sh).
if [[ $- == *i* ]] && command -v uv >/dev/null; then
    lazy_completion uv uv generate-shell-completion bash
    if command -v uvx >/dev/null; then
        lazy_completion uvx uvx --generate-shell-completion bash
    fi
fi
