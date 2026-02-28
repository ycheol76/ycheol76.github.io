#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  cilium-ebpf-tracer.sh monitor [--node <node>] [--filter <expr>]
  cilium-ebpf-tracer.sh drops [--node <node>]
  cilium-ebpf-tracer.sh flow [--from-pod <ns/pod>] [--to-pod <ns/pod>] [--verdict <FORWARDED|DROPPED>]
  cilium-ebpf-tracer.sh map [--node <node>] [--map-name <name>]

Description:
  Cilium이 설치된 Kubernetes 클러스터에서 eBPF 관찰 명령을 쉽게 실행하기 위한 래퍼 스크립트.

Requirements:
  - kubectl
  - Cilium DaemonSet(cilium) / Hubble 활성화
USAGE
}

require_bin() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "[ERROR] '$1' 명령을 찾을 수 없습니다." >&2
    exit 1
  }
}

pick_cilium_pod() {
  local node="${1:-}"
  if [[ -n "$node" ]]; then
    kubectl -n kube-system get pod -l k8s-app=cilium \
      --field-selector "spec.nodeName=${node}" \
      -o jsonpath='{.items[0].metadata.name}'
  else
    kubectl -n kube-system get pod -l k8s-app=cilium \
      -o jsonpath='{.items[0].metadata.name}'
  fi
}

run_in_cilium() {
  local pod="$1"
  shift
  kubectl -n kube-system exec -it "$pod" -- "$@"
}

require_bin kubectl

[[ $# -lt 1 ]] && { usage; exit 1; }

SUBCMD="$1"
shift || true

NODE=""
FILTER=""
FROM_POD=""
TO_POD=""
VERDICT=""
MAP_NAME="cilium_ct4_global"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --node)
      NODE="$2"; shift 2;;
    --filter)
      FILTER="$2"; shift 2;;
    --from-pod)
      FROM_POD="$2"; shift 2;;
    --to-pod)
      TO_POD="$2"; shift 2;;
    --verdict)
      VERDICT="$2"; shift 2;;
    --map-name)
      MAP_NAME="$2"; shift 2;;
    -h|--help)
      usage; exit 0;;
    *)
      echo "[ERROR] 알 수 없는 옵션: $1" >&2
      usage
      exit 1
      ;;
  esac
done

CILIUM_POD="$(pick_cilium_pod "$NODE")"
[[ -z "$CILIUM_POD" ]] && { echo "[ERROR] cilium pod를 찾을 수 없습니다." >&2; exit 1; }

echo "[INFO] Target Cilium pod: $CILIUM_POD"

case "$SUBCMD" in
  monitor)
    if [[ -n "$FILTER" ]]; then
      run_in_cilium "$CILIUM_POD" cilium monitor --type trace --related-to "$FILTER"
    else
      run_in_cilium "$CILIUM_POD" cilium monitor --type trace
    fi
    ;;

  drops)
    run_in_cilium "$CILIUM_POD" cilium monitor --type drop
    ;;

  flow)
    CMD=(hubble observe --follow)
    [[ -n "$FROM_POD" ]] && CMD+=(--from-pod "$FROM_POD")
    [[ -n "$TO_POD" ]] && CMD+=(--to-pod "$TO_POD")
    [[ -n "$VERDICT" ]] && CMD+=(--verdict "$VERDICT")
    run_in_cilium "$CILIUM_POD" "${CMD[@]}"
    ;;

  map)
    run_in_cilium "$CILIUM_POD" bpftool map show
    echo
    echo "[INFO] map dump: ${MAP_NAME}"
    run_in_cilium "$CILIUM_POD" cilium bpf map list | grep "$MAP_NAME" || true
    ;;

  *)
    echo "[ERROR] 알 수 없는 서브커맨드: $SUBCMD" >&2
    usage
    exit 1
    ;;
esac
