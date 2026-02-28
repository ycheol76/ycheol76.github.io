# 9주차 - Kubernetes 운영 모니터링 도구 개발

## 미리보기

아래 3개 엔드포인트만 먼저 확인하면 문서의 핵심 흐름을 빠르게 파악할 수 있습니다.

- `GET /health/summary` : 노드/파드 상태를 한 번에 요약
- `GET /pods/restart-top?limit=5` : 최근 1시간 재시작 Top 파드 확인
- `GET /anomaly/cpu` : 네임스페이스별 CPU 이상 징후 확인

예시 응답:

```json
{
  "nodes": {"ready": 3, "total": 3},
  "pods": {"running": 48, "pending": 1, "failed": 0}
}
```

```json
[
  {"namespace": "payments", "pod": "api-7f5f9d", "restarts_1h": 6},
  {"namespace": "orders", "pod": "worker-558db", "restarts_1h": 4}
]
```

```json
{
  "count": 1,
  "items": [
    {"namespace": "payments", "cpu_cores": 1.12, "threshold": 0.8}
  ]
}
```

빠른 실행 흐름:

1. Prometheus/Grafana/Alertmanager 설치
2. `ops-monitor-api` 배포
3. Grafana에서 API 결과와 Prometheus 패널을 함께 구성
4. Alertmanager를 Slack/Webhook과 연결

## 1) 목표

쿠버네티스 운영에서 가장 자주 놓치는 영역은 다음 3가지입니다.

- **가용성(Availability)**: 파드 재시작/크래시, 노드 NotReady
- **성능(Performance)**: CPU/Memory/네트워크 급증, 요청 지연 증가
- **신뢰성(Reliability)**: 장애 징후를 늦게 탐지하거나 원인 추적이 어려운 문제

이번 실습에서는 위 문제를 줄이기 위해, **Prometheus + Grafana + Alertmanager** 기반의 모니터링 스택에
운영 맞춤형 API(`ops-monitor-api`)를 추가해 **상태 요약/이상 징후/알림 연계**를 구현하는 방법을 정리합니다.

---

## 2) 아키텍처

```text
[Kubernetes Cluster]
   ├─ kube-state-metrics
   ├─ node-exporter
   ├─ cAdvisor / kubelet metrics
   └─ Application Pods (custom metrics)

        ↓ scrape

[Prometheus] ── rules ──> [Alertmanager] ──> Slack/Email/Webhook
      │
      └─ query API
            ↓
      [ops-monitor-api (FastAPI)]
            ├─ /health/summary
            ├─ /pods/restart-top
            └─ /anomaly/cpu
            ↓
        [Grafana Dashboard]
```

### 구성 요소 역할

- **Prometheus**: 시계열 메트릭 수집/저장 및 PromQL 질의
- **Alertmanager**: 경보 그룹화, 중복 억제, 수신 채널 전파
- **Grafana**: 운영 시각화(대시보드)
- **ops-monitor-api**: 운영 관점 요약 API(팀별 포맷으로 재가공)

---

## 3) 개발 요구사항 정의

### 기능 요구사항

1. 클러스터 헬스 요약 제공
   - Ready 노드 수 / 전체 노드 수
   - Running 파드 수 / Pending, Failed 파드 수
2. 재시작이 많은 파드 Top-N 조회
3. CPU 이상 징후(최근 5분 평균 > 임계치) 네임스페이스 단위 탐지
4. 알림(Webhook/Slack) 연동

### 비기능 요구사항

- API 응답 1초 이내(캐시 사용)
- 장애 시 read-only 모드로 동작
- 구성값(임계치, 라벨 필터) 환경변수화

---

## 4) `ops-monitor-api` 예시 코드

아래 코드는 Prometheus HTTP API를 호출해 운영 지표를 가공하는 최소 예시입니다.

```python
# app/main.py
import os
from fastapi import FastAPI
import requests

PROM_URL = os.getenv("PROM_URL", "http://prometheus-server.monitoring.svc:9090")
CPU_THRESHOLD = float(os.getenv("CPU_THRESHOLD", "0.8"))

app = FastAPI(title="ops-monitor-api")


def prom_query(query: str):
    resp = requests.get(f"{PROM_URL}/api/v1/query", params={"query": query}, timeout=5)
    resp.raise_for_status()
    return resp.json()["data"]["result"]


@app.get("/health/summary")
def health_summary():
    ready_nodes = prom_query('sum(kube_node_status_condition{condition="Ready",status="true"})')
    total_nodes = prom_query("count(kube_node_info)")

    running_pods = prom_query('sum(kube_pod_status_phase{phase="Running"})')
    pending_pods = prom_query('sum(kube_pod_status_phase{phase="Pending"})')
    failed_pods = prom_query('sum(kube_pod_status_phase{phase="Failed"})')

    def v(result):
        return float(result[0]["value"][1]) if result else 0.0

    return {
        "nodes": {"ready": v(ready_nodes), "total": v(total_nodes)},
        "pods": {
            "running": v(running_pods),
            "pending": v(pending_pods),
            "failed": v(failed_pods),
        },
    }


@app.get("/pods/restart-top")
def restart_top(limit: int = 10):
    query = (
        "topk(%d, sum by(namespace,pod) "
        "(increase(kube_pod_container_status_restarts_total[1h])))" % limit
    )
    result = prom_query(query)
    return [
        {
            "namespace": r["metric"].get("namespace", "unknown"),
            "pod": r["metric"].get("pod", "unknown"),
            "restarts_1h": float(r["value"][1]),
        }
        for r in result
    ]


@app.get("/anomaly/cpu")
def cpu_anomaly():
    query = (
        "sum by(namespace) (rate(container_cpu_usage_seconds_total{container!=\"\",pod!=\"\"}[5m]))"
    )
    result = prom_query(query)

    anomalies = []
    for r in result:
        cpu = float(r["value"][1])
        if cpu > CPU_THRESHOLD:
            anomalies.append(
                {
                    "namespace": r["metric"].get("namespace", "unknown"),
                    "cpu_cores": cpu,
                    "threshold": CPU_THRESHOLD,
                }
            )

    return {"count": len(anomalies), "items": anomalies}
```

### 컨테이너 이미지 빌드

```dockerfile
# Dockerfile
FROM python:3.11-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app ./app
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
```

```txt
# requirements.txt
fastapi==0.115.0
uvicorn==0.30.6
requests==2.32.3
```

---

## 5) Kubernetes 배포 예시

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ops-monitor-api
  namespace: monitoring
spec:
  replicas: 2
  selector:
    matchLabels:
      app: ops-monitor-api
  template:
    metadata:
      labels:
        app: ops-monitor-api
    spec:
      containers:
        - name: api
          image: ghcr.io/example/ops-monitor-api:0.1.0
          ports:
            - containerPort: 8000
          env:
            - name: PROM_URL
              value: http://prometheus-server.monitoring.svc:9090
            - name: CPU_THRESHOLD
              value: "0.8"
          resources:
            requests:
              cpu: 100m
              memory: 128Mi
            limits:
              cpu: 500m
              memory: 512Mi
---
apiVersion: v1
kind: Service
metadata:
  name: ops-monitor-api
  namespace: monitoring
spec:
  selector:
    app: ops-monitor-api
  ports:
    - port: 80
      targetPort: 8000
```

---

## 6) 경보 규칙 예시(PrometheusRule)

```yaml
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: ops-monitor-rules
  namespace: monitoring
spec:
  groups:
    - name: ops.rules
      rules:
        - alert: PodFrequentRestarts
          expr: sum by(namespace,pod) (increase(kube_pod_container_status_restarts_total[15m])) > 3
          for: 5m
          labels:
            severity: warning
          annotations:
            summary: "Pod restart 증가"
            description: "{{ $labels.namespace }}/{{ $labels.pod }} 재시작이 최근 15분간 3회 초과"

        - alert: NodeNotReady
          expr: kube_node_status_condition{condition="Ready",status="true"} == 0
          for: 10m
          labels:
            severity: critical
          annotations:
            summary: "Node NotReady"
            description: "{{ $labels.node }} 노드 상태 확인 필요"
```

---

## 7) 운영 체크리스트

- 대시보드 최소 3개 분리
  - 클러스터 헬스
  - 워크로드(네임스페이스/서비스)
  - 장애 분석(재시작, OOMKilled, 5xx)
- 알림 소음 줄이기
  - `for:` 조건으로 순간 스파이크 제거
  - 업무시간/야간 채널 분리
  - 동일 이슈 그룹화(Route + Group By)
- SLO 연계
  - 에러율/지연을 경보가 아닌 **서비스 목표(SLO)** 와 연결

---

## 8) 확장 아이디어

1. **로그 연계**: Loki/ELK와 연결해 알림 발생 시 로그 링크 자동 제공
2. **오토 리메디에이션**: 특정 알림에 대해 Runbook Job 자동 실행
3. **비용 가시화**: 네임스페이스별 리소스 사용량을 비용으로 환산
4. **멀티 클러스터 관제**: Thanos/Mimir 도입으로 장기 보관 및 통합 조회

---

## 9) 결론

모니터링 도구 개발의 핵심은 “메트릭 수집” 자체보다,
**운영자가 즉시 의사결정할 수 있는 형태로 데이터를 가공**하는 데 있습니다.

Prometheus/Grafana를 기반으로 `ops-monitor-api`를 추가하면,
팀의 운영 규칙에 맞는 API와 대시보드를 빠르게 제공할 수 있고,
장애 탐지 → 원인 분석 → 대응까지의 시간을 크게 줄일 수 있습니다.
