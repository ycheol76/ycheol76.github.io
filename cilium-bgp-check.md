# Cilium BGP 연동 점검 스크립트

Cilium CNI에서 BGP 피어링이 **정상(Established)** 인지 빠르게 확인하기 위한 점검 스크립트입니다.

## 파일

- `scripts/cilium-bgp-check.sh`

## 사용법

```bash
# 전체 노드의 cilium pod 대상 점검
./scripts/cilium-bgp-check.sh

# 특정 노드만 점검
./scripts/cilium-bgp-check.sh --node ip-10-0-1-12

# 상세 출력 포함
./scripts/cilium-bgp-check.sh --verbose
```

## 판별 기준

- 정상: 각 대상 pod에서 `cilium bgp peers` 결과에 `Established` 세션이 확인됨
- 비정상: `Established` 세션이 없거나, cilium pod 조회/명령 실행 실패

## 종료 코드

- `0`: 정상
- `1`: 비정상

## 운영 팁

- `--node`로 장애 의심 노드만 빠르게 좁혀 점검할 수 있습니다.
- 자동화 파이프라인에서는 종료 코드(0/1)로 알람 연동하세요.
