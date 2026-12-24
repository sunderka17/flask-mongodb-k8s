#!/usr/bin/env bash
# Deploys everything, tests it, and saves all output to results.txt
set -eo pipefail
cd "$(dirname "$0")"
exec > >(tee results.txt) 2>&1
step() { echo; echo "===== $* ====="; }

if ! command -v minikube >/dev/null; then
  curl -sLo /tmp/minikube https://storage.googleapis.com/minikube/releases/latest/minikube-linux-amd64
  sudo install /tmp/minikube /usr/local/bin/minikube
fi
if ! command -v kubectl >/dev/null; then
  V=$(curl -sL https://dl.k8s.io/release/stable.txt)
  curl -sLo /tmp/kubectl "https://dl.k8s.io/release/$V/bin/linux/amd64/kubectl"
  sudo install /tmp/kubectl /usr/local/bin/kubectl
fi

step "Start cluster"
minikube start --driver=docker --cpus=2 --memory=3000
minikube addons enable metrics-server

step "Build and load image"
docker build -t flask-mongo:v1 .
minikube image load flask-mongo:v1

step "Deploy"
kubectl apply -f k8s/
kubectl rollout status statefulset/mongo --timeout=300s
kubectl rollout status deployment/flask-app --timeout=300s
kubectl get pods,svc,pv,pvc,hpa

step "Endpoint tests"
kubectl port-forward service/flask-service 5000:5000 >/dev/null &
PF=$!
trap 'kill $PF 2>/dev/null || true' EXIT
sleep 5
curl -s localhost:5000/; echo
curl -s -X POST -H "Content-Type: application/json" -d '{"sampleKey":"sampleValue"}' localhost:5000/data
curl -s localhost:5000/data

step "Auth test: query without credentials (should fail)"
kubectl exec mongo-0 -- mongosh --quiet flask_db --eval 'db.data.find()' || true

step "Persistence test: delete MongoDB pod, then read again"
kubectl delete pod mongo-0
sleep 5
kubectl rollout status statefulset/mongo --timeout=300s
sleep 10
curl -s localhost:5000/data

step "DNS test"
kubectl exec deploy/flask-app -- python -c "import socket; print(socket.gethostbyname('mongodb-service.default.svc.cluster.local'))"

step "Waiting for metrics"
sleep 90
kubectl get hpa flask-hpa

step "Load test (about 4 minutes)"
kubectl run load-generator --image=busybox:1.36 --restart=Never -- /bin/sh -c \
  'for i in $(seq 1 30); do (while true; do wget -q -O- http://flask-service:5000/ >/dev/null; done) & done; wait'
for i in $(seq 1 12); do
  sleep 20
  date +%T
  kubectl get hpa flask-hpa --no-headers
  kubectl get pods -l app=flask-app --no-headers
done
kubectl top pods || true
kubectl describe hpa flask-hpa
kubectl delete pod load-generator --now
step "Done. Output saved in results.txt"
