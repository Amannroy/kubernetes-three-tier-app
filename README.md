# Assignment 2: Three-Tier Application on Kubernetes with Helm

A three-tier web application deployed to a local Kubernetes cluster with **one Helm chart** (`three-tier-app`). It uses **only pre-built public container images**: no Dockerfiles and no custom images.

| Tier | What runs | Public image |
|---|---|---|
| Presentation | **nginx** serving a static web page (from a ConfigMap) | `nginx:1.30-alpine` |
| Application | **PostgREST**, a ready-made server that turns PostgreSQL tables into a REST API | `postgrest/postgrest:v16.8` |
| Data | **PostgreSQL 16** with persistent storage | `postgres:16.16-alpine` |

> **Status:** the chart was installed and tested on a local Docker Desktop Kubernetes cluster on 14 December 2026. The real results are in [Verified results](#12-verified-results).

---

## Table of contents

1. [Architecture](#1-architecture)
2. [Technologies and images](#2-technologies-and-images)
3. [Folder structure](#3-folder-structure)
4. [Prerequisites](#4-prerequisites)
5. [Installation](#5-installation)
6. [Check the deployment](#6-check-the-deployment)
7. [Open the application](#7-open-the-application)
8. [Test the API](#8-test-the-api)
9. [Helm test](#9-helm-test)
10. [Verify the NetworkPolicy](#10-verify-the-networkpolicy)
11. [Cleanup](#11-cleanup)
12. [Verified results](#12-verified-results)
13. [Troubleshooting](#13-troubleshooting)
14. [Design notes and limitations](#14-design-notes-and-limitations)

---

## 1. Architecture

```
 Browser ── http://localhost:8080
              │  kubectl port-forward -n traefik svc/traefik 8080:80
              ▼
 ┌────────────────────────── namespace: traefik ──────────────────────────┐
 │  Traefik ingress controller  (reads the Ingress + Middleware below)    │
 └───────────────┬───────────────────────────────────┬────────────────────┘
                 │ "/" (everything else)             │ "/api..."  → strip "/api"
 ┌───────────────▼────────── namespace: three-tier ──▼────────────────────┐
 │  Service three-tier-app-frontend :80   Service three-tier-app-backend :3000
 │        │                                    │                          │
 │  Deployment frontend (2 pods)         Deployment backend (2 pods)      │
 │  nginx, role: frontend                PostgREST, role: backend         │
 │                                             │ PGHOST=three-tier-app-postgres
 │                                             ▼ :5432                    │
 │                                Service three-tier-app-postgres :5432   │
 │                                             │  (ClusterIP)             │
 │   NetworkPolicy: only role=backend ──►  StatefulSet postgres (1 pod)   │
 │   may connect on TCP 5432               role: database                 │
 │                                             │                          │
 │   Secret three-tier-app-db-credentials      PVC data-…-postgres-0 (1Gi)│
 │   (database, username, password)            default StorageClass       │
 └────────────────────────────────────────────────────────────────────────┘
```

**How a request flows:**

1. The browser opens `http://localhost:8080/`. Traefik matches the Ingress rule `/` and forwards the request to the **frontend** Service, and nginx returns `index.html`.
2. The page's JavaScript calls `fetch("/api/messages")` on the same address. Traefik matches the rule `/api` and its **strip-prefix Middleware** removes `/api`. The **backend** Service then receives `/messages`.
3. PostgREST turns `/messages` into `SELECT … FROM api.messages`. It connects to the **PostgreSQL Service** using the username and password from the **Secret**.
4. The **NetworkPolicy** makes sure that only pods labelled `role: backend` can open a connection to PostgreSQL on port 5432.

**Why PostgREST is the backend.** The assignment requires public, pre-built images. PostgREST is an official, widely used image that:
- connects to PostgreSQL using the standard settings `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER` and `PGPASSWORD`
- has separate health endpoints: `/live` (is the process alive?) and `/ready` (can it reach the database?)

Both were tested before the chart was written (see [Verified results](#12-verified-results)).

---

## 2. Technologies and images

| Area | Technology |
|---|---|
| Kubernetes cluster | Docker Desktop's built-in Kubernetes, v1.36.1 (a single-node cluster, `kindnet` network plugin with NetworkPolicy support) |
| Packaging | Helm v4.3.3, one chart: `three-tier-app` |
| Ingress controller | **Traefik** v3.8.1, official Helm chart `traefik/traefik` **43.2.0** |
| Storage | Default StorageClass `standard` (`rancher.io/local-path`) |
| Database | `postgres:16.16-alpine` (official image) |
| Backend | `postgrest/postgrest:v16.8` (official PostgREST image) |
| Frontend | `nginx:1.30-alpine` (official image) |
| `helm test` pod | `busybox:1.37` (official image) |

Why Traefik and not ingress-nginx: the `kubernetes/ingress-nginx` project was retired and its repository archived in March 2026. Traefik is maintained and supports standard Kubernetes Ingress objects.

---

## 3. Folder structure

```
kubernetes-project/
├── README.md                              # this file
└── three-tier-app/                        # the Helm chart
    ├── Chart.yaml                         # chart name and version
    ├── values.yaml                        # all settings (images, replicas, ports, resources, switches)
    ├── .helmignore
    └── templates/
        ├── _helpers.tpl                   # shared names and labels (including the "role" label)
        ├── NOTES.txt                      # message Helm prints after install
        ├── secret.yaml                    # DB credentials; random password, kept on upgrades
        ├── postgres-configmap.yaml        # setup SQL: table api.messages + read-only role
        ├── postgres-statefulset.yaml      # PostgreSQL StatefulSet + PVC template
        ├── postgres-service.yaml          # ClusterIP Service :5432 (used by the backend)
        ├── postgres-headless-service.yaml # headless Service for the StatefulSet's pod DNS name
        ├── backend-deployment.yaml        # PostgREST, 2 replicas, probes, resources
        ├── backend-service.yaml           # ClusterIP Service :3000
        ├── frontend-configmap.yaml        # the web page (index.html)
        ├── frontend-deployment.yaml       # nginx, 2 replicas, probes, resources
        ├── frontend-service.yaml          # ClusterIP Service :80
        ├── ingress.yaml                   # /api -> backend, / -> frontend
        ├── traefik-middleware.yaml        # Traefik "strip /api" rule
        ├── networkpolicy.yaml             # only role=backend -> PostgreSQL :5432
        └── tests/
            └── test-api.yaml              # `helm test` pod
```

### How each requirement is implemented

| # | Requirement | Where |
|---|---|---|
| 1 | One Helm chart `three-tier-app` | `Chart.yaml` |
| 2 | PostgreSQL as a StatefulSet | `postgres-statefulset.yaml` |
| 3 | PVC using the default StorageClass | `volumeClaimTemplates` in the StatefulSet, **without** `storageClassName` |
| 4 | Credentials in a Secret | `secret.yaml`; used through `secretKeyRef` by the database and the backend |
| 5 | PostgreSQL ClusterIP Service on 5432 | `postgres-service.yaml` |
| 6 | Backend Deployment with 2 replicas | `backend-deployment.yaml` (`backend.replicas: 2`) |
| 7 | Backend connects using the Secret and the database Service | `PGHOST=three-tier-app-postgres`; `PGUSER`, `PGPASSWORD` and `PGDATABASE` from the Secret |
| 8 | CPU and memory requests and limits | `resources` for each tier in `values.yaml` |
| 9 | Readiness and liveness probes | database: `pg_isready`; backend: `/ready` and `/live`; frontend: `GET /` |
| 10 | Backend ClusterIP Service | `backend-service.yaml` |
| 11 | Frontend Deployment with 1–2 replicas | `frontend-deployment.yaml` (2 replicas) |
| 12 | Frontend API requests reach the backend | the page calls `/api/messages`, which the Ingress routes to the backend |
| 13 | Ingress: `/api` → backend, `/` → frontend | `ingress.yaml` + `traefik-middleware.yaml` |
| 14 | NetworkPolicy: only `role: backend` → PostgreSQL 5432 | `networkpolicy.yaml` |
| 15 | README | this file |

Settings you can change in `values.yaml` (or with `--set`):

| Setting | Default | Meaning |
|---|---|---|
| `backend.replicas` / `frontend.replicas` | `2` / `2` | Number of pods |
| `database.persistence.size` | `1Gi` | Size of the database volume |
| `database.password` | `""` | Empty means a random password is generated. Don't put real passwords in files. |
| `ingress.className` | `traefik` | IngressClass to use |
| `ingress.host` | `""` | Empty means any hostname (e.g. `localhost`) |
| `ingress.stripApiPrefix` | `true` | Remove `/api` before forwarding to the backend (needs Traefik) |
| `networkPolicy.enabled` | `true` | Create the database NetworkPolicy |

---

## 4. Prerequisites

- **Docker Desktop** with **Kubernetes enabled** (Settings → Kubernetes). Check:
  ```bash
  kubectl config current-context      # should print: docker-desktop
  kubectl get nodes                   # STATUS should be Ready
  ```
- **kubectl** (included with Docker Desktop)
- **Helm 3 or later** (tested with v4.3.3). On Windows: `winget install Helm.Helm`, then open a **new** terminal so `helm` is on the PATH.
  ```bash
  helm version
  ```
- **A default StorageClass** (Docker Desktop provides `standard`):
  ```bash
  kubectl get storageclass            # one entry should say (default)
  ```
- **A network plugin that enforces NetworkPolicy.** Docker Desktop's cluster uses `kindnet`, whose log shows the policy engine starting:
  ```bash
  kubectl logs -n kube-system ds/kindnet | grep -i "policy engine"
  ```
  Without an enforcing plugin, NetworkPolicy objects are accepted but **ignored**.

> **Windows PowerShell:** `curl` is an alias for a different command there. Type **`curl.exe`** instead of `curl` in the commands below. `grep` is not available in PowerShell either; use Git Bash, or leave the `| grep …` part out.

All commands are run from the `kubernetes-project` folder.

---

## 5. Installation

### Step 1: install the Traefik ingress controller (once per cluster)

An **Ingress** is only a set of routing rules. An **Ingress controller** (here Traefik) is the program that actually receives the traffic and follows those rules. A fresh Docker Desktop cluster has none.

```bash
helm repo add traefik https://traefik.github.io/charts
helm repo update traefik
helm install traefik traefik/traefik --version 43.2.0 \
  --namespace traefik --create-namespace --wait --timeout 5m
```
(In PowerShell, write the `helm install` command on one line, without the `\`.)

Check that Traefik is ready:

```bash
kubectl get pods,svc -n traefik         # traefik pod 1/1 Running; Service "traefik" with port 80
kubectl get ingressclass                # traefik   traefik.io/ingress-controller
kubectl get crd middlewares.traefik.io  # needed by the chart's strip-/api rule
```

### Step 2: install the application chart

```bash
helm lint ./three-tier-app              # optional: check the chart first
helm install three-tier-app ./three-tier-app \
  --namespace three-tier --create-namespace --wait --timeout 5m
```

- `--create-namespace` creates the `three-tier` namespace.
- `--wait` makes Helm wait until all pods are Ready.

The first start takes about a minute, because PostgreSQL initialises its database.

To apply later changes to the chart: `helm upgrade three-tier-app ./three-tier-app -n three-tier`. The database password is kept.

---

## 6. Check the deployment

```bash
helm list -A                                    # both releases: STATUS deployed
kubectl get pods -n three-tier                  # 5 pods, all 1/1 Running
kubectl get statefulset,deployment -n three-tier
kubectl get svc -n three-tier                   # 4 Services (backend, frontend, postgres, postgres-headless)
kubectl get endpointslices -n three-tier        # which pod IPs each Service sends traffic to
kubectl get pvc -n three-tier                   # data-three-tier-app-postgres-0  Bound  1Gi  standard
kubectl get ingress -n three-tier               # three-tier-app  class traefik
kubectl get middleware.traefik.io -n three-tier # three-tier-app-strip-api
kubectl get networkpolicy -n three-tier         # three-tier-app-postgres-allow-backend-only
kubectl get secret -n three-tier                # three-tier-app-db-credentials (3 keys)
```

Logs:

```bash
kubectl logs -n three-tier three-tier-app-postgres-0 | grep "ready to accept connections"
# expected: "database system is ready to accept connections"
kubectl logs -n three-tier deploy/three-tier-app-backend | grep "Successfully connected"
# expected: "Successfully connected to PostgreSQL 16.16 ..."
```

---

## 7. Open the application

Forward Traefik to your computer. **Keep this terminal open** while you use the app:

```bash
kubectl port-forward -n traefik svc/traefik 8080:80
```

Then open **http://localhost:8080** in a browser. The page should show:

> Hello from PostgreSQL! This message travelled: database -> backend (PostgREST) -> Ingress -> your browser.

Stop the port-forward with `Ctrl+C`.

---

## 8. Test the API

With the port-forward from section 7 running, in another terminal:

```bash
curl -i http://localhost:8080/                         # 200, Server: nginx  -> frontend
curl -i http://localhost:8080/api/messages             # 200, Server: postgrest -> backend + database
curl "http://localhost:8080/api/messages?select=text"  # PostgREST query syntax: only the text column
curl -i http://localhost:8080/api/does_not_exist       # 404 from PostgREST: table 'api.does_not_exist' not found
curl -i http://localhost:8080/messages                 # 404 from nginx: without /api it goes to the frontend
```

How to read the results:

- **The `Server:` response header** shows which tier answered: `nginx/…` is the frontend, `postgrest/…` is the backend.
- **`/api/does_not_exist`** returns `Could not find the table 'api.does_not_exist'`. That proves the backend received `/does_not_exist`, so Traefik **removed `/api`**.

Calling the backend from inside the cluster, without the Ingress:

```bash
kubectl run api-check -n three-tier --rm -i --quiet --restart=Never --image=busybox:1.37 -- \
  wget -qO- http://three-tier-app-backend:3000/messages
```

---

## 9. Helm test

The chart includes a test pod (`templates/tests/test-api.yaml`). It checks, from inside the cluster, that:

1. the frontend Service returns the web page, and
2. the backend Service returns the message stored in PostgreSQL.

```bash
helm test three-tier-app -n three-tier --logs
```

Expected: `Phase: Succeeded` and two `OK` lines. The test pod is deleted automatically after it succeeds.

---

## 10. Verify the NetworkPolicy

The policy `three-tier-app-postgres-allow-backend-only` selects the PostgreSQL pod. It allows exactly one kind of incoming traffic: **TCP 5432 from pods labelled `role: backend`**. Everything else is dropped.

```bash
kubectl describe networkpolicy -n three-tier three-tier-app-postgres-allow-backend-only
```

Each test below starts a temporary pod with a chosen label, runs one command and removes the pod (`--rm`). `--quiet` hides kubectl's own status messages. `pg_isready` only checks whether PostgreSQL answers on the port, so no password is needed.

**1. A pod labelled `role: backend` is allowed:**
```bash
kubectl run np-test-backend -n three-tier --rm -i --quiet --restart=Never \
  --image=postgres:16.16-alpine --labels=role=backend -- \
  pg_isready -h three-tier-app-postgres -p 5432 -t 5
```
Expected: `three-tier-app-postgres:5432 - accepting connections`

**2. A pod labelled `role: frontend` is blocked:**
```bash
kubectl run np-test-frontend -n three-tier --rm -i --quiet --restart=Never \
  --image=postgres:16.16-alpine --labels=role=frontend -- \
  pg_isready -h three-tier-app-postgres -p 5432 -t 5
```
Expected: `three-tier-app-postgres:5432 - no response`, followed by `pod three-tier/np-test-frontend terminated (Error)`. The "Error" only means `pg_isready` exited with code 2 (no response), which is the expected result here.

**3. An unrelated pod (no `role` label) is blocked:**
```bash
kubectl run np-test-unrelated -n three-tier --rm -i --quiet --restart=Never \
  --image=postgres:16.16-alpine -- \
  pg_isready -h three-tier-app-postgres -p 5432 -t 5
```
Expected: `no response`.

**4. The real frontend pods are blocked, but can still reach the backend:**
```bash
kubectl exec -n three-tier deploy/three-tier-app-frontend -- sh -c "nc -z -w 5 three-tier-app-postgres 5432 && echo CONNECTED || echo BLOCKED"
kubectl exec -n three-tier deploy/three-tier-app-frontend -- sh -c "nc -z -w 5 three-tier-app-backend 3000 && echo CONNECTED || echo BLOCKED"
```
Expected: `BLOCKED` for PostgreSQL, `CONNECTED` for the backend. The second command proves the network works and that it's the policy blocking port 5432.

**5. The real backend pods are allowed.** Their logs show `Successfully connected to PostgreSQL` (section 6), and `/api/messages` returns data (section 8).

> Blocked connections **time out** rather than being refused, because the policy silently drops the packets.

---

## 11. Cleanup

> **Important:** `helm uninstall` does **not** delete the database volume (PVC) or the database Secret. This is deliberate. Reinstalling the chart finds the same data **and** the same password. Deleting the database data is a separate, explicit step (step 2).

**Step 1: remove the application** (pods, Services, Ingress, NetworkPolicy, ConfigMaps):
```bash
helm uninstall three-tier-app -n three-tier
kubectl get pvc,secret -n three-tier       # the PVC and three-tier-app-db-credentials are still there
```

**Step 2: delete the database data permanently.** ⚠️ This cannot be undone:
```bash
kubectl delete pvc data-three-tier-app-postgres-0 -n three-tier
kubectl delete secret three-tier-app-db-credentials -n three-tier
kubectl delete namespace three-tier
```

- **The volume:** the PersistentVolume behind the PVC uses the reclaim policy `Delete`. Deleting the PVC therefore also deletes the volume and its files.
- **Delete the PVC and the Secret together.** If you keep the PVC but delete the Secret, a reinstall generates a new password that doesn't match the one stored inside the old database files.

**Step 3 (optional): remove Traefik:**
```bash
helm uninstall traefik -n traefik
kubectl delete namespace traefik
helm repo remove traefik
```

Helm does **not** remove the custom resource definitions (CRDs) that Traefik installed: 25 in total, 10 `*.traefik.io` and 15 `*.hub.traefik.io`. They do nothing on their own. To remove them as well (bash):
```bash
kubectl get crd -o name | grep -E "traefik\.io" | xargs kubectl delete
```

---

## 12. Verified results

All results below are real, recorded on 14 December 2026 on Docker Desktop Kubernetes v1.36.1.

### Before deployment

| Check | Result |
|---|---|
| Images tested together in plain Docker: PostgREST v16.8 with PostgreSQL 16.16, using only the `PG*` settings | `GET /messages` returned the table row; `/live` and `/ready` returned 200; after stopping the database, `/ready` returned **503** while `/live` stayed 200 |
| `helm lint --strict ./three-tier-app` | 1 chart linted, 0 failed (only `[INFO] icon is recommended`) |
| `helm template` + `kubeconform -strict` (Kubernetes 1.36 schemas, including Traefik's Middleware) | 14 resources per render; 28 of 28 valid across two renders |

### Deployment

| Check | Result |
|---|---|
| `helm install traefik traefik/traefik --version 43.2.0 …` | `STATUS: deployed`; Traefik v3.8.1 pod 1/1 Running |
| `kubectl get ingressclass` | `traefik (default)`, controller `traefik.io/ingress-controller` |
| `middlewares.traefik.io` CRD | present, `traefik.io/v1alpha1` |
| `helm install three-tier-app ./three-tier-app -n three-tier --create-namespace --wait` | `STATUS: deployed`, revision 1 |
| Pods | postgres-0, 2 backend and 2 frontend pods: all **1/1 Running, 0 restarts** |
| PVC | `data-three-tier-app-postgres-0` **Bound**, 1Gi, RWO, StorageClass `standard` |
| Service endpoints | backend 2 pod IPs, frontend 2, postgres 1, postgres-headless 1 |
| Startup | The backend's readiness probe returned 503 a few times while PostgreSQL ran its first-time setup. The backends were kept out of service but **not restarted**, then logged `Successfully connected to PostgreSQL 16.16`. |
| Password in logs | The generated password appeared in **0** pod logs |

### Tests

| Test | Result |
|---|---|
| `curl -i http://localhost:8080/` | `HTTP/1.1 200 OK`, `Server: nginx/1.30.9`, page title "Three-Tier App on Kubernetes" |
| `curl -i http://localhost:8080/api/messages` | `HTTP/1.1 200 OK`, `Server: postgrest/16.8`, `[{"id":1,"text":"Hello from PostgreSQL! …"}]` |
| `/api/messages?select=text` | `[{"text":"Hello from PostgreSQL! …"}]` |
| `/api/does_not_exist` | HTTP 404, `Could not find the table 'api.does_not_exist'`: `/api` was removed |
| `/messages` (no `/api`) | HTTP 404 from `nginx/1.30.9` (frontend) |
| `helm test three-tier-app -n three-tier --logs` | `Phase: Succeeded`; "1. Frontend page: OK", "2. Backend API reading from PostgreSQL: OK" |
| `role: backend` pod → PostgreSQL 5432 | **allowed**: `accepting connections`; `psql` read `appuser\|Hello from PostgreSQL! …` |
| `role: frontend` pod → PostgreSQL 5432 | **blocked**: `no response`; `psql`: `timeout expired` |
| Unrelated pod → PostgreSQL 5432 (Service and direct pod IP) | **blocked**: `no response` / `timeout expired` |
| Real frontend pod → PostgreSQL 5432 | **blocked** (`nc`: not connected); the same pod → backend 3000: **connected** |
| Real backend pods → PostgreSQL | **allowed**: both logged `Successfully connected`, and the API returned data |

**Not tested:** the page was not opened in a real browser during the recorded tests. `curl http://localhost:8080/api/messages` sends the same request the page's JavaScript makes, from the same address.

---

## 13. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `helm install three-tier-app …` fails with `no matches for kind "Middleware" in version "traefik.io/v1alpha1"` | Traefik (and its CRDs) is not installed | Do [Step 1](#step-1-install-the-traefik-ingress-controller-once-per-cluster) first, or install with `--set ingress.stripApiPrefix=false` (then `/api/messages` reaches the backend as `/api/messages` and returns 404) |
| `helm: command not found` right after installing Helm | The terminal was opened before Helm was installed | Open a new terminal |
| Backend pods `0/1 Running` for the first minute; events show `Readiness probe failed … 503` | PostgreSQL is still initialising. `/ready` returns 503 until the database answers. | Wait. This is the readiness probe working as designed. If it lasts several minutes, check `kubectl logs -n three-tier three-tier-app-postgres-0`. |
| Backend log: `password authentication failed` after a reinstall | The PVC was kept but the Secret was deleted, so the new random password doesn't match the old database | Delete **both** the PVC and the Secret (section 11, step 2) and reinstall, or restore the old password with `--set database.password=…` |
| PVC stays `Pending` | No default StorageClass | `kubectl get storageclass`. One class must be marked `(default)`. |
| `localhost:8080` refuses connections | The port-forward isn't running, or port 8080 is in use | Run the port-forward from section 7, or use another local port, e.g. `8081:80` |
| `curl` in PowerShell shows strange output or asks for parameters | In Windows PowerShell, `curl` is an alias for `Invoke-WebRequest` | Use `curl.exe` |
| The frontend can reach PostgreSQL | The network plugin doesn't enforce NetworkPolicy | Check the plugin (section 4). Docker Desktop's `kindnet` does enforce it. |

---

## 14. Design notes and limitations

- **Readiness vs liveness on the backend.**
  - **Readiness `/ready`** depends on the database. If PostgreSQL is down, the backend stops receiving traffic.
  - **Liveness `/live`** does not depend on the database. A database outage therefore doesn't make Kubernetes restart healthy backend pods.
- **Secret handling.**
  - The password is generated randomly on first install and is never written in `values.yaml`.
  - The Secret has `helm.sh/resource-policy: keep`, so it stays together with the PVC.
  - Kubernetes Secrets are only base64-encoded, not encrypted. A production cluster would add encryption at rest or an external secret manager.
- **The setup SQL runs only once.** It runs on the first start with an empty volume. Changing `postgres-configmap.yaml` later doesn't change an existing database.
- **The API is read-only.** The `web_anon` role can only `SELECT` from `api.messages`.
- **The NetworkPolicy only matches pods in the same namespace.** `from.podSelector` without a `namespaceSelector` matches only pods in `three-tier`. A `role: backend` pod in another namespace would therefore also be blocked. That's standard Kubernetes behaviour; it was not tested here.
- **Single database pod.** The StatefulSet runs one PostgreSQL pod, with no replication or backups. That's enough for this assignment, but not for production.
- **HTTP only.** No TLS certificate is configured on the Ingress.
- **Local access.** Access uses `kubectl port-forward`. Traefik's `LoadBalancer` Service also got an address (`172.19.0.5`) inside Docker Desktop's network, but port-forwarding is the method that was tested.
- **The strip rule covers the whole Ingress.** The `/api` strip-prefix Middleware is attached to the whole Ingress, so it would also apply to frontend paths starting with `/api`. The frontend has no such paths, and `/` and `/messages` were verified to reach nginx unchanged.
