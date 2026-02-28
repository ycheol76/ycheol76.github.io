# Cilium eBPF Shell Tracer

Cilium CNI 환경에서 **쉘 명령어 기반**으로 네트워크 흐름/드롭을 빠르게 확인하기 위한 실전 가이드입니다.

## 1) 준비 조건

- Kubernetes 클러스터에 Cilium 설치
- `kubectl` 사용 가능
- (권장) Hubble 활성화

## 2) 트레이서 스크립트

저장 위치: `scripts/cilium-ebpf-tracer.sh`

```bash
# 도움말
./scripts/cilium-ebpf-tracer.sh --help

# trace 모니터링
./scripts/cilium-ebpf-tracer.sh monitor

# 특정 endpoint 기준 trace
./scripts/cilium-ebpf-tracer.sh monitor --filter 1234

# drop 이벤트만 추적
./scripts/cilium-ebpf-tracer.sh drops

# hubble flow 추적
./scripts/cilium-ebpf-tracer.sh flow --from-pod default/client --to-pod default/server --verdict DROPPED

# eBPF map 확인
./scripts/cilium-ebpf-tracer.sh map --map-name cilium_ct4_global
```

## 3) 빠른 분석 루틴

1. `drops`로 드롭 이벤트부터 확인
2. `flow`로 source/destination + verdict 확인
3. `monitor`로 datapath trace 상세 분석
4. `map`으로 conntrack/LB map 상태 점검

## 4) 자주 보는 포인트

- Policy Drop: NetworkPolicy/CiliumNetworkPolicy 매칭 실패
- CT/Service map: stale entry 또는 NAT 불일치
- Node별 편차: `--node <node-name>`로 특정 노드 cilium pod 지정

## 5) 참고

- 스크립트는 `kube-system`의 `k8s-app=cilium` 라벨을 기준으로 cilium pod를 자동 선택합니다.
- 운영 환경에서는 `kubectl exec -it` 권한(RBAC)과 audit 정책을 확인하세요.
