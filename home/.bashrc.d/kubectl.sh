# shellcheck shell=bash
# kubectl
# https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/
# Uncomment defaults to use them on every machine, or set them in ~/.bashrc.d/local.sh for this one; values already set
# take precedence. Kubeconfig files hold cluster credentials; keep them out of this repository.
# export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/config}  # colon-separated files are merged
# export KUBE_EDITOR=${KUBE_EDITOR:-vim}

# The first Tab after kubectl loads its completion (see 00-completion.sh).
if [[ $- == *i* ]] && command -v kubectl >/dev/null; then
    lazy_completion kubectl kubectl completion bash
    # alias k=kubectl && complete_alias k
fi
