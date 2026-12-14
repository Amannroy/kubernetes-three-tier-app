# Three-Tier Application on Kubernetes with Helm

## 1. Project Overview

This project runs a three-tier web application on a local Kubernetes cluster (Docker Desktop), installed with **one Helm chart**.
It has an **Nginx** frontend, a **PostgREST** backend and a **PostgreSQL** database with persistent storage.
A **Traefik Ingress** sends each browser request to the right tier, and a **NetworkPolicy** lets only the backend talk to the database.
Everything uses official, pre-built public images: no Dockerfiles and no custom images.

---

## 2. Technologies Used

| Technology | What it does in this project |
|---|---|
| **Docker Desktop Kubernetes** | A local, single-node Kubernetes cluster |
| **Helm** | Installs all the Kubernetes resources together as one package (the `three-tier-app` chart) |
| **Nginx** (`nginx:1.30-alpine`) | Frontend: serves the web page (2 replicas) |
| **PostgREST** (`postgrest/postgrest:v16.8`) | Backend (2 replicas): a ready-made program that turns database tables into a web API automatically. The table `api.messages` becomes the URL `/messages`, with no backend code to write. |
| **PostgreSQL** (`postgres:16.16-alpine`) | Database: a StatefulSet with 1 pod and a 1Gi persistent volume, so data survives restarts |
| **Traefik** | Ingress controller: sends `/api` requests to the backend and everything else to the frontend |
| **Kubernetes Secret** | Holds the database name, username and password |
| **NetworkPolicy** | A firewall rule inside the cluster: only backend pods may connect to the database |

---

## 3. How the Project Works

```
 Browser ── http://localhost:8080
              │  (kubectl port-forward to Traefik)
              ▼
          Traefik Ingress
           │                         │
     "/" (everything else)    "/api..." (the "/api" prefix is removed)
           ▼                         ▼
   Frontend Service :80      Backend Service :3000
   Nginx, 2 pods             PostgREST, 2 pods  (role: backend)
                                     │  credentials from the Secret
                                     ▼
                             PostgreSQL Service :5432
                             StatefulSet, 1 pod + 1Gi PVC
                             NetworkPolicy: only role=backend may connect
```

1. The browser opens `http://localhost:8080/`. Traefik sends it to the **frontend**, which returns the web page.
2. The page calls `/api/messages`. Traefik removes `/api` and sends `/messages` to the **backend**.
3. The backend reads the `api.messages` table from the **database**, logging in with the credentials from the **Secret**, and the message appears on the page.

On first start, a setup script (`postgres-configmap.yaml`) creates the `api.messages` table and a read-only database role.

---

## 4. Project Structure

```
kubernetes-project/
├── README.md
└── three-tier-app/                        # the Helm chart
    ├── Chart.yaml                         # chart name and version
    ├── values.yaml                        # images, replicas, ports, resources, on/off switches
    └── templates/
        ├── secret.yaml                    # database credentials (random password)
        ├── postgres-statefulset.yaml      # PostgreSQL + persistent volume
        ├── postgres-configmap.yaml        # setup SQL: messages table + read-only role
        ├── backend-deployment.yaml        # PostgREST, 2 replicas
        ├── frontend-deployment.yaml       # Nginx, 2 replicas
        ├── frontend-configmap.yaml        # the web page (index.html)
        ├── ingress.yaml                   # /api -> backend, / -> frontend
        ├── traefik-middleware.yaml        # removes "/api" before it reaches the backend
        ├── networkpolicy.yaml             # only role=backend -> PostgreSQL :5432
        └── tests/test-api.yaml            # `helm test` pod
```

The remaining templates are the three Services, the PostgreSQL headless Service, `_helpers.tpl` and `NOTES.txt`.

---

## 5. How to Run the Project

**You need:** Docker Desktop with **Kubernetes enabled** (Settings → Kubernetes), which includes `kubectl`, and **Helm 3 or later** (Windows: `winget install Helm.Helm`, then open a new terminal). Run all commands from the `kubernetes-project` folder.

```bash
kubectl config current-context      # docker-desktop
kubectl get nodes                   # STATUS: Ready
kubectl get storageclass            # one entry marked (default)
helm version
```

**Step 1: Install Traefik** (only once per cluster):

```bash
helm repo add traefik https://traefik.github.io/charts
helm repo update traefik
helm install traefik traefik/traefik --version 43.2.0 --namespace traefik --create-namespace --wait --timeout 5m
```

**Step 2: Install the application** (the first start takes about a minute):

```bash
helm lint ./three-tier-app
helm install three-tier-app ./three-tier-app --namespace three-tier --create-namespace --wait --timeout 5m
```

**Step 3: Check that everything is running:**

```bash
kubectl get pods -n three-tier          # 5 pods, all 1/1 Running
kubectl get pvc -n three-tier           # data-three-tier-app-postgres-0  Bound  1Gi
kubectl get ingress,networkpolicy -n three-tier
```

**Step 4: Open the application.** Run this and **keep the terminal open**:

```bash
kubectl port-forward -n traefik svc/traefik 8080:80
```

Then open **http://localhost:8080**. The page should show:

> Hello from PostgreSQL! This message travelled: database -> backend (PostgREST) -> Ingress -> your browser.

### Cleanup

**Option 1: Remove the application, keep the data.** Deletes the pods, Services, Ingress and NetworkPolicy. The database volume and the Secret are **kept on purpose**, so reinstalling (Step 2) brings back the same data:

```bash
helm uninstall three-tier-app -n three-tier
```

**Option 2: Also delete the database permanently.** ⚠️ This cannot be undone. Run it after Option 1. Delete the volume and the Secret **together**, or a reinstall will create a new password that does not match the old data:

```bash
kubectl delete pvc data-three-tier-app-postgres-0 -n three-tier
kubectl delete secret three-tier-app-db-credentials -n three-tier
kubectl delete namespace three-tier
```

**Optional: remove Traefik:** `helm uninstall traefik -n traefik`

---

## 6. How to Test

> On Windows PowerShell, type `curl.exe` instead of `curl`.

**API tests** (with the port-forward from Step 4 running, in a second terminal):

```bash
curl -i http://localhost:8080/                       # 200, Server: nginx      -> frontend
curl -i http://localhost:8080/api/messages           # 200, Server: postgrest  -> backend + database
curl -i http://localhost:8080/api/does_not_exist     # 404 from PostgREST: proves "/api" was removed
```

**Helm test** (checks the frontend and the backend-to-database path from inside the cluster):

```bash
helm test three-tier-app -n three-tier --logs        # expected: Phase: Succeeded and two OK lines
```

**NetworkPolicy test.** Each command starts a short-lived test pod with a chosen label and asks "can I reach the database?" (`pg_isready`), then deletes the pod. A pod labelled as the **backend** should get through; a pod labelled as the **frontend** should be blocked.

```bash
kubectl run np-test-backend -n three-tier --rm -i --quiet --restart=Never --image=postgres:16.16-alpine --labels=role=backend -- pg_isready -h three-tier-app-postgres -p 5432 -t 5
```

Expected: `accepting connections` (allowed).

```bash
kubectl run np-test-frontend -n three-tier --rm -i --quiet --restart=Never --image=postgres:16.16-alpine --labels=role=frontend -- pg_isready -h three-tier-app-postgres -p 5432 -t 5
```

Expected: `no response`, then `pod ... terminated (Error)`. Here "Error" is the correct result: the connection was blocked.

---

## 7. Security

- **Database credentials:** stored in a Kubernetes **Secret**. On first install the chart generates a **random 24-character password**, so no password is written in `values.yaml` or any other file.
- **Network access:** the **NetworkPolicy** allows only pods labelled `role: backend` to connect to PostgreSQL on port 5432. The frontend and all other pods are blocked.
- **No direct outside access:** all Services are `ClusterIP` (reachable only inside the cluster). The only way in is through the Traefik Ingress.
- **Read-only API:** anonymous API requests use the `web_anon` database role, which can only read the `api.messages` table.
- **Backend container:** runs as a non-root user with privilege escalation disabled.
- **Health checks:** every tier has readiness and liveness probes, so traffic only goes to healthy pods and broken pods are restarted.

**Limitations:** Kubernetes Secrets are only base64-encoded, not encrypted (production would add encryption at rest or an external secret manager). The Ingress uses HTTP only, and the database is a single pod without replication or backups.
