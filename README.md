# Flask + MongoDB on Kubernetes (Minikube)

## Files
`app.py`, `requirements.txt`, `Dockerfile`, `k8s/` (Secret, MongoDB, Flask, HPA), `run.sh` (deploy and test)

## Prerequisites
Docker, Minikube, kubectl.

## Build and push the image
```bash
docker login
docker build -t <dockerhub-user>/flask-mongo:v1 .
docker push <dockerhub-user>/flask-mongo:v1
```
To deploy from the registry, set `image:` in `k8s/03-flask.yaml` to that name. By default a local image is used.

## Deploy
Quick way: `./run.sh`. Manual steps:
```bash
minikube start --driver=docker --cpus=2 --memory=3000
minikube addons enable metrics-server
docker build -t flask-mongo:v1 .
minikube image load flask-mongo:v1
kubectl apply -f k8s/
kubectl get pods,svc,pvc,hpa
kubectl port-forward service/flask-service 5000:5000
```
In another terminal:
```bash
curl http://localhost:5000/
curl -X POST -H "Content-Type: application/json" -d '{"sampleKey":"sampleValue"}' http://localhost:5000/data
curl http://localhost:5000/data
```
The NodePort service is also reachable via `minikube service flask-service --url`.

## DNS resolution
CoreDNS runs in the cluster and creates records for Services. Each pod's `/etc/resolv.conf` points to the cluster DNS service and has search domains, so the Flask pod can use the short name `mongodb-service`, which expands to `mongodb-service.default.svc.cluster.local`. Because this Service is headless (`clusterIP: None`), DNS returns the MongoDB pod IP directly, and the pod also has the stable name `mongo-0.mongodb-service`. The app gets the host from `MONGO_HOST` and credentials from the Secret.

## Resource requests and limits
A **request** is what the scheduler reserves for a container when choosing a node. A **limit** is the maximum it may use: CPU above the limit is throttled, while exceeding the memory limit gets the container OOM-killed. They keep one pod from starving others. HPA CPU utilization is measured against the request, so 70% of 200m is about 140m per pod. Both apps use request 0.2 CPU / 250M and limit 0.5 CPU / 500M.

## Design choices
| Choice | Why | Alternative not used |
|---|---|---|
| StatefulSet for MongoDB | Stable pod name and storage | Deployment: no stable identity |
| Headless ClusterIP Service | Internal only, standard for StatefulSets | NodePort/LoadBalancer would expose the database |
| NodePort for Flask | Simple local access | LoadBalancer needs `minikube tunnel` |
| Static hostPath PV + PVC | Explicit and easy to inspect on one node | Dynamic provisioning; hostPath is unsuitable for multi-node production |
| Separate app user (readWrite on `flask_db`) | Least privilege | Connecting as root |
| Kubernetes Secret | Keeps credentials out of code and image | Hardcoding. Secrets are only base64-encoded by default; production needs encryption at rest or a secret manager |
| Gunicorn | Production WSGI server | Flask development server |
| Single MongoDB replica | Enough for this task | Replica set for high availability |
| WiredTiger cache 0.25 GB | Fits the 500M memory limit | Default cache size |

The init script creates the app user only when the data directory is empty. To change credentials later, update the user in MongoDB or reset the volume.

## Testing scenarios and results
`run.sh` tests the endpoints, rejection of unauthenticated queries, data persistence after deleting `mongo-0`, DNS lookup, and autoscaling (30 parallel request loops for about 4 minutes).

### Results
- `/` returned the welcome message; POST to `/data` inserted a record and GET returned it.
- A query without credentials failed with "requires authentication".
- The record was still there after deleting the `mongo-0` pod.
- `mongodb-service.default.svc.cluster.local` resolved to 10.244.0.7.
- Under load, the HPA scaled Flask from 2 to 3 pods. After scaling, average CPU was 61-68% (target 70%), about 122m per pod.

Full output is in `results.txt`.

### Issues encountered
- Early on, the HPA reported that it could not fetch CPU metrics while metrics were not yet available. It later received them and scaled.
- Scaling stopped at 3 of 5 replicas because average CPU fell below the 70% target. The load generator used about 891m CPU on the 2-CPU node, which may have limited the traffic it could produce.

### Screenshots

![Test screenshot 1](screenshots/Image%2024-12-26%20at%2011.23%E2%80%AFAM.png)

![Test screenshot 2](screenshots/Image%2024-12-26%20at%2011.24%E2%80%AFAM.png)
