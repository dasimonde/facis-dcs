#!/usr/bin/env bash
# Render checks for the monitoring stack (DCS-FR-UC-09-2, DCS-NFR-SEC-14): the
# dashboard is valid JSON, the stack is closed to other pods and has no
# ingress. Needs helm, python3 with PyYAML.
# Run: bash deployment/helm/tests/monitoring_test.sh
set -euo pipefail

CHART_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ACK=(--set federatedCatalogue.remote.acknowledgeAdminAllTrustBoundary=true)
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

render() { helm template dcs "$CHART_DIR" -n dcs "${ACK[@]}" "$@"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

render >"$TMP/off.yaml"
grep -q 'grafana_dashboard\|monitoring-grafana' "$TMP/off.yaml" && fail "monitoring objects rendered while monitoring.enabled is false"

render --set monitoring.enabled=true >"$TMP/metrics.yaml"
render --set monitoring.enabled=true --set logging.enabled=true >"$TMP/logs.yaml"
python3 - "$TMP/metrics.yaml" "$TMP/logs.yaml" <<'EOF2' || fail "monitoring render"
import json, sys, yaml
B = 'dcs-digital-contracting-service'
def load(f):
    return {(x['kind'], x['metadata']['name']): x for x in yaml.safe_load_all(open(f)) if x}
def panels(objs):
    cm = objs['ConfigMap', B + '-dashboard']
    assert cm['metadata']['labels']['grafana_dashboard'] == '1'
    return json.loads(cm['data']['dcs-health.json'])['panels']
metrics, logs = load(sys.argv[1]), load(sys.argv[2])
assert {p['datasource']['type'] for p in panels(metrics)} == {'prometheus'}, 'log panels without a log store'
assert {p['datasource']['type'] for p in panels(logs)} == {'prometheus', 'loki'}
assert all('namespace=\\"dcs\\"' in json.dumps(p['targets']) for p in panels(logs))
assert logs['ConfigMap', B + '-loki-datasource']['data']['loki-datasource.yaml'].count('manageAlerts: false') == 1
def peers(name):
    rules = metrics['NetworkPolicy', B + '-monitoring-' + name]['spec']['ingress']
    return [([p['port'] for p in r['ports']], [f['podSelector']['matchLabels']['app.kubernetes.io/name'] for f in r['from']]) for r in rules]
assert peers('grafana') == [([3000], ['prometheus'])], peers('grafana')
assert peers('prometheus') == [([9090], ['grafana'])], peers('prometheus')
assert peers('kube-state-metrics') == [([8080], ['prometheus'])], peers('kube-state-metrics')
# The policies select the pods the stack renders.
pods = [x['spec']['template']['metadata']['labels'] for (k, _), x in metrics.items() if k in ('Deployment', 'StatefulSet')]
for name in ('grafana', 'kube-state-metrics'):
    sel = metrics['NetworkPolicy', B + '-monitoring-' + name]['spec']['podSelector']['matchLabels']
    assert any(sel.items() <= p.items() for p in pods), name
kinds = {k for k, _ in metrics}
assert 'DaemonSet' not in kinds, 'node exporter rendered'
for (k, n), x in metrics.items():
    if k == 'Service' and ('grafana' in n or 'prometheus' in n):
        assert x['spec'].get('type', 'ClusterIP') == 'ClusterIP', n
    assert not (k == 'Ingress' and ('grafana' in n or 'prometheus' in n)), n
rule = metrics['PrometheusRule', B]['spec']['groups'][0]['rules']
slow = next(r for r in rule if r['alert'] == 'DCSSlowResponses')
assert 'path!="/api/contract/events"' in slow['expr']
EOF2

echo 'monitoring render tests passed'
