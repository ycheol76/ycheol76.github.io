#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="kube-system"
LABEL_SELECTOR="k8s-app=cilium"
VERBOSE=0
NODE=""

usage() {
  cat <<'USAGE'
Usage:
  cilium-bgp-check.sh [--node <node-name>] [--verbose]

Description:
  Cilium BGP 연동 상태를 점검하여 정상/비정상을 판별합니다.

Checks:
  1) Cilium Pod 조회
  2) cilium status 상 BGP control plane 활성 여부
  3) cilium bgp peers 결과에서 Established 세션 존재 여부

Exit code:
  0 = 정상
  1 = 비정상
USAGE
}

require_bin() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "[ERROR] '$1' 명령을 찾을 수 없습니다." >&2
    exit 1
  }
}

log() { echo "[INFO] $*"; }
warn() { echo "[WARN] $*"; }
err() { echo "[ERROR] $*"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --node)
      NODE="$2"
      shift 2
      ;;
    --verbose)
      VERBOSE=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      err "알 수 없는 옵션: $1"
      usage
      exit 1
      ;;
  esac
done

require_bin kubectl

if [[ -n "$NODE" ]]; then
  PODS=$(kubectl -n "$NAMESPACE" get pod -l "$LABEL_SELECTOR" --field-selector "spec.nodeName=${NODE}" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
else
  PODS=$(kubectl -n "$NAMESPACE" get pod -l "$LABEL_SELECTOR" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
fi

if [[ -z "$PODS" ]]; then
  err "Cilium Pod를 찾을 수 없습니다. (namespace=${NAMESPACE}, selector=${LABEL_SELECTOR}, node=${NODE:-all})"
  exit 1
fi

log "검사 대상 Cilium Pod"
printf '%s\n' "$PODS"

TOTAL=0
PASS=0
FAIL=0

for pod in $PODS; do
  TOTAL=$((TOTAL + 1))
  log "[$pod] BGP 상태 점검 시작"

  STATUS_OUTPUT=$(kubectl -n "$NAMESPACE" exec "$pod" -- cilium status 2>&1 || true)

  if [[ $VERBOSE -eq 1 ]]; then
    echo "----- [$pod] cilium status -----"
    echo "$STATUS_OUTPUT"
  fi

  if ! grep -Eiq 'BGP Control Plane:\s*enabled|BGP Control Plane:\s*ok' <<<"$STATUS_OUTPUT"; then
    warn "[$pod] cilium status에서 BGP Control Plane 활성/정상 문구를 찾지 못했습니다."
  fi

  PEER_OUTPUT=$(kubectl -n "$NAMESPACE" exec "$pod" -- cilium bgp peers 2>&1 || true)

  if [[ $VERBOSE -eq 1 ]]; then
    echo "----- [$pod] cilium bgp peers -----"
    echo "$PEER_OUTPUT"
  fi

  if grep -Eiq 'established' <<<"$PEER_OUTPUT"; then
    log "[$pod] BGP 세션 Established 확인 (정상)"
    PASS=$((PASS + 1))
  else
    err "[$pod] BGP 세션 Established 미확인 (비정상)"
    FAIL=$((FAIL + 1))
  fi

done

echo
log "요약: total=${TOTAL}, pass=${PASS}, fail=${FAIL}"

if [[ $FAIL -gt 0 ]]; then
  err "Cilium BGP 연동 상태: 비정상"
  exit 1
fi

log "Cilium BGP 연동 상태: 정상"
