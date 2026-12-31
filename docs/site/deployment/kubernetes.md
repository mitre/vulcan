# Kubernetes Deployment

::: danger These manifests are unverified
Nothing on this page is exercised by CI, and the project does not publish a
Helm chart. The manifests below are a starting point written from the
Dockerfile and Compose files, not a deployment anyone runs: no job applies
them to a cluster, so a broken selector or a missing Secret is not caught
before you hit it.

Treat them as a worked example to adapt and review, not as a tested recipe.
Vulcan's CI-covered deployment paths are [Docker Compose](docker) and
[bare metal](bare-metal).
:::

## Overview

Vulcan can be deployed to Kubernetes using the example manifests below. This guide covers deployment, configuration, and best practices for running Vulcan in a Kubernetes environment.

## Prerequisites

- Kubernetes cluster (1.21+)
- kubectl configured with cluster access
- PostgreSQL database (can be in-cluster or external)
- Ingress controller (nginx recommended)
- Persistent storage provisioner (for database if in-cluster)
- SSL/TLS certificates (cert-manager recommended)

## Architecture

### Components

1. **Vulcan Web Application** - Rails application pods
2. **PostgreSQL Database** - Data persistence layer
3. **Ingress Controller** - External access and SSL termination
4. **ConfigMaps** - Application configuration
5. **Secrets** - Sensitive credentials
6. **Services** - Internal networking
7. **PersistentVolumeClaims** - Database storage

## Quick Start

### 1. Create Namespace

```bash
kubectl create namespace vulcan
```

### 2. Configure Secrets

Create comprehensive secrets for your deployment:

```yaml
# k8s-vulcan-secrets.yaml
apiVersion: v1
kind: Secret
metadata:
  name: vulcansecrets
  namespace: vulcan
type: Opaque
stringData:
  postgresql-password: "secure_database_password"
  key-base: "$(openssl rand -hex 64)"
  ldap-password: "ldap_service_account_password"
  oidc-client-secret: "your_oidc_client_secret"
```

Generate secure values:
```bash
# Generate SECRET_KEY_BASE
echo "key-base: $(openssl rand -hex 64)"
```

Apply the secret:
```bash
kubectl apply -f k8s-vulcan-secrets.yaml
```

### 3. Create ConfigMap

```yaml
# k8s-vulcan-config.yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: vulcan-config
  namespace: vulcan
data:
  vulcan-config.yml: |
    production:
      welcome_text: "Welcome to Vulcan"
      contact_email: "admin@example.com"
      app_url: "https://vulcan.example.com"
      
      smtp:
        enabled: true
        settings:
          address: smtp.example.com
          port: 587
          domain: example.com
          authentication: plain
          # user_name automatically defaults to contact_email if not specified
          # user_name: admin@example.com  # Override only if different from contact_email
          enable_starttls_auto: true
      
      local_login:
        enabled: true
        email_confirmation: false
        session_timeout: "1h"  # Accepts: 30s, 15m, 1h, or plain seconds (900)
      
      user_registration:
        enabled: true
      
      project:
        create_permission_enabled: true
```

Apply the ConfigMap:
```bash
kubectl apply -f k8s-vulcan-config.yaml
```

### 4. Deploy Vulcan

Complete deployment with all production settings:

```yaml
# k8s-vulcan-deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: vulcan-web
  namespace: vulcan
  labels:
    app: vulcan-web
spec:
  replicas: 2
  revisionHistoryLimit: 10
  selector:
    matchLabels:
      app: vulcan-web
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1
      maxUnavailable: 0
  template:
    metadata:
      labels:
        app: vulcan-web
    spec:
      automountServiceAccountToken: false  # Security best practice
      containers:
      - name: vulcan-web
        # Released tags carry no leading "v" (the release workflow strips it):
        # mitre/vulcan:<x.y.z>, or mitre/vulcan:release-latest for the newest release.
        # Pin a specific version in production.
        image: mitre/vulcan:release-latest
        imagePullPolicy: Always
        ports:
        - containerPort: 3000
          name: vulcan-web
        resources:
          requests:
            cpu: "500m"
            memory: 1Gi
          limits:
            cpu: "1000m"
            memory: 2Gi
        volumeMounts:
        - name: config-volume
          mountPath: /rails/config/vulcan.yml
          subPath: vulcan-config.yml
        env:
        # Database Configuration
        - name: DATABASE_PASSWORD
          valueFrom:
            secretKeyRef:
              name: vulcansecrets
              key: postgresql-password
        - name: DATABASE_URL
          value: postgres://vulcan:$(DATABASE_PASSWORD)@postgresql:5432/vulcan_production
        
        # Rails Configuration
        - name: RAILS_ENV
          value: production
        # The production environment logs to stdout and serves static files by
        # default; RAILS_LOG_TO_STDOUT and RAILS_SERVE_STATIC_FILES are not read.
        - name: SECRET_KEY_BASE
          valueFrom:
            secretKeyRef:
              name: vulcansecrets
              key: key-base
        
        # Application Configuration
        - name: VULCAN_WELCOME_TEXT
          value: "Welcome to Vulcan - Kubernetes Deployment"
        - name: VULCAN_CONTACT_EMAIL
          value: "vulcan-admin@example.com"
        - name: VULCAN_APP_URL
          value: "https://vulcan.example.com"
        - name: VULCAN_SESSION_TIMEOUT
          value: "15m"    # DoD: 15m for users, 10m for admin
        
        # Classification Banner (DoD deployments)
        # - name: VULCAN_BANNER_ENABLED
        #   value: "true"
        # - name: VULCAN_BANNER_TEXT
        #   value: "UNCLASSIFIED"
        # - name: VULCAN_BANNER_BACKGROUND_COLOR
        #   value: "#007a33"
        # - name: VULCAN_BANNER_TEXT_COLOR
        #   value: "#ffffff"

        # Consent/Terms of Use Modal
        # - name: VULCAN_CONSENT_ENABLED
        #   value: "true"
        # - name: VULCAN_CONSENT_VERSION
        #   value: "1"
        # - name: VULCAN_CONSENT_TITLE
        #   value: "Acceptable Use Policy"
        # - name: VULCAN_CONSENT_CONTENT
        #   value: "By using this system you agree to the **acceptable use policy**."
        # - name: VULCAN_CONSENT_TTL
        #   value: "0"    # 0 = per-session (DoD default), or e.g. 24h, 12h

        # LDAP Configuration (if using)
        - name: VULCAN_ENABLE_LDAP
          value: "true"
        - name: VULCAN_LDAP_HOST
          value: "ldap.example.com"
        - name: VULCAN_LDAP_PORT
          value: "636"
        - name: VULCAN_LDAP_TITLE
          value: "Corporate LDAP"
        - name: VULCAN_LDAP_ATTRIBUTE
          value: "sAMAccountName"
        - name: VULCAN_LDAP_ENCRYPTION
          value: "simple_tls"
        - name: VULCAN_LDAP_BIND_DN
          value: "CN=vulcan.svcacct,OU=Service Accounts,DC=example,DC=com"
        - name: VULCAN_LDAP_ADMIN_PASS
          valueFrom:
            secretKeyRef:
              name: vulcansecrets
              key: ldap-password
        - name: VULCAN_LDAP_BASE
          value: "DC=example,DC=com"
        
        # OIDC Configuration (if using)
        - name: VULCAN_ENABLE_OIDC
          value: "false"
        - name: VULCAN_OIDC_ISSUER_URL
          value: "https://your-idp.example.com"
        - name: VULCAN_OIDC_CLIENT_ID
          value: "vulcan-kubernetes"
        - name: VULCAN_OIDC_CLIENT_SECRET
          valueFrom:
            secretKeyRef:
              name: vulcansecrets
              key: oidc-client-secret
        
        # Health Checks
        # /up = fast liveness (no DB), /health_check = readiness (DB check)
        livenessProbe:
          httpGet:
            path: /up
            port: 3000
          initialDelaySeconds: 10
          periodSeconds: 30
          timeoutSeconds: 5
          failureThreshold: 3
        readinessProbe:
          httpGet:
            path: /health_check
            port: 3000
          initialDelaySeconds: 30
          periodSeconds: 10
          timeoutSeconds: 5
          successThreshold: 1
        startupProbe:
          httpGet:
            path: /up
            port: 3000
          initialDelaySeconds: 0
          periodSeconds: 10
          timeoutSeconds: 5
          failureThreshold: 30
      
      volumes:
      - name: config-volume
        configMap:
          name: vulcan-config
---
apiVersion: v1
kind: Service
metadata:
  name: vulcan
  namespace: vulcan
spec:
  # Must match the Deployment's pod labels (app: vulcan-web) or the Service
  # gets zero endpoints and the Ingress routes nowhere.
  selector:
    app: vulcan-web
  ports:
  - protocol: TCP
    port: 80
    targetPort: 3000
```

### 4. Configure Ingress

```yaml
# k8s-vulcan-ingress.yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: vulcan
  namespace: vulcan
  annotations:
    nginx.ingress.kubernetes.io/rewrite-target: /
    cert-manager.io/cluster-issuer: letsencrypt-prod
spec:
  tls:
  - hosts:
    - vulcan.example.com
    secretName: vulcan-tls
  rules:
  - host: vulcan.example.com
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: vulcan
            port:
              number: 80
```

## Configuration

### ConfigMap for Non-Sensitive Settings

Environment variables are an alternative to the mounted `vulcan.yml` above.
Give this ConfigMap a different name — reusing `vulcan-config` would replace
the ConfigMap that holds the `vulcan-config.yml` key and break the volume
mount's `subPath`.

```yaml
# k8s-vulcan-env.yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: vulcan-env
  namespace: vulcan
data:
  VULCAN_ENABLE_OIDC: "true"
  VULCAN_OIDC_ISSUER_URL: "https://your-domain.okta.com"
  VULCAN_OIDC_CLIENT_ID: "your-client-id"
  VULCAN_CONTACT_EMAIL: "vulcan-admin@example.com"
  VULCAN_APP_URL: "https://vulcan.example.com"
```

A ConfigMap only reaches the container if the Deployment asks for it, so add
it to the `vulcan-web` container spec:

```yaml
        envFrom:
        - configMapRef:
            name: vulcan-env
```

### Database Setup

#### Option 1: External Database

Use a managed database service (RDS, Cloud SQL, etc.) and provide the connection string in the secret.

#### Option 2: In-Cluster PostgreSQL

Deploy PostgreSQL using Helm:

```bash
helm repo add bitnami https://charts.bitnami.com/bitnami
helm install postgres bitnami/postgresql \
  --namespace vulcan \
  --set auth.database=vulcan \
  --set auth.username=vulcan \
  --set persistence.size=10Gi
```

### Persistent Storage

For file uploads, configure a PersistentVolume:

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: vulcan-uploads
  namespace: vulcan
spec:
  accessModes:
  - ReadWriteMany
  resources:
    requests:
      storage: 5Gi
```

Mount in deployment:
```yaml
volumeMounts:
- name: uploads
  mountPath: /rails/storage
volumes:
- name: uploads
  persistentVolumeClaim:
    claimName: vulcan-uploads
```

## Database Backup

### Automated Backup CronJob

```yaml
apiVersion: batch/v1
kind: CronJob
metadata:
  name: vulcan-db-backup
  namespace: vulcan
spec:
  schedule: "0 2 * * *"  # Daily at 2 AM
  jobTemplate:
    spec:
      template:
        spec:
          containers:
          - name: postgres-backup
            image: postgres:18
            env:
            # The Secret created in step 2 of the Quick Start. This page never
            # creates a "postgres-secret".
            - name: PGPASSWORD
              valueFrom:
                secretKeyRef:
                  name: vulcansecrets
                  key: postgresql-password
            command:
            - /bin/bash
            - -c
            - |
              DATE=$(date +%Y%m%d_%H%M%S)
              # Host is the PostgreSQL Service name. The Bitnami chart installed
              # as release "postgres" below creates "postgres-postgresql";
              # change it to match your own database Service.
              pg_dump -h postgres-postgresql -U vulcan vulcan > /backup/vulcan_$DATE.sql
              # Upload to S3 or other storage
              # aws s3 cp /backup/vulcan_$DATE.sql s3://backups/vulcan/
            volumeMounts:
            - name: backup
              mountPath: /backup
          volumes:
          - name: backup
            emptyDir: {}
          restartPolicy: OnFailure
```

## Scaling

### Horizontal Pod Autoscaler

```yaml
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: vulcan-hpa
  namespace: vulcan
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    # The Deployment created above is named vulcan-web.
    name: vulcan-web
  minReplicas: 2
  maxReplicas: 10
  metrics:
  - type: Resource
    resource:
      name: cpu
      target:
        type: Utilization
        averageUtilization: 70
  - type: Resource
    resource:
      name: memory
      target:
        type: Utilization
        averageUtilization: 80
```

## Monitoring

### Health Checks

Vulcan provides health endpoints for Kubernetes probes:

| Endpoint | Purpose | Use For |
|----------|---------|---------|
| `/up` | Liveness probe (process alive, no DB check) | `livenessProbe` |
| `/health_check` | Readiness probe (database connected) | `readinessProbe` |
| `/health_check/database` | Database connectivity only | Custom checks |
| `/health_check/migrations` | Pending migrations status | CI/CD pipelines |

## Security Best Practices

1. **Network Policies**: Restrict pod-to-pod communication
2. **Pod Security**: Run as non-root user
3. **Secrets Management**: Use sealed-secrets or external-secrets
4. **RBAC**: Limit service account permissions
5. **Image Security**: Scan images regularly
6. **Resource Limits**: Always set resource requests/limits

### Example Network Policy

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: vulcan-netpol
  namespace: vulcan
spec:
  # Selects the web pods by the labels the Deployment actually sets.
  podSelector:
    matchLabels:
      app: vulcan-web
  policyTypes:
  - Ingress
  - Egress
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          name: ingress-nginx
    ports:
    - protocol: TCP
      port: 3000
  egress:
  - to:
    # Match your PostgreSQL pods' labels. The Bitnami chart labels them
    # app.kubernetes.io/name: postgresql, not app: postgres.
    - podSelector:
        matchLabels:
          app.kubernetes.io/name: postgresql
    ports:
    - protocol: TCP
      port: 5432
```

## Troubleshooting

### Common Issues

1. **Database Connection Failed**
   ```bash
   kubectl logs -n vulcan deployment/vulcan-web
   kubectl describe pod -n vulcan -l app=vulcan-web
   ```

2. **Asset Compilation Issues**

   The assets are compiled into the image when it is built, and the image has no Node.js, so they cannot be
   compiled in a running pod. Deploy an image that was built completely:
   ```bash
   kubectl set image -n vulcan deployment/vulcan-web vulcan-web=mitre/vulcan:<version>
   ```

3. **Migration Pending**
   ```bash
   kubectl exec -n vulcan deployment/vulcan-web -- rails db:migrate
   ```

### Debug Commands

```bash
# Get pod status
kubectl get pods -n vulcan

# View logs
kubectl logs -n vulcan -l app=vulcan-web --tail=100

# Execute shell in pod
kubectl exec -it -n vulcan deployment/vulcan-web -- bash

# Check events
kubectl get events -n vulcan --sort-by='.lastTimestamp'
```

## Production Checklist

- [ ] TLS/SSL configured
- [ ] Database backups configured
- [ ] Monitoring/alerting set up
- [ ] Resource limits defined
- [ ] Network policies in place
- [ ] Secrets properly managed
- [ ] High availability (multiple replicas)
- [ ] Persistent storage for uploads
- [ ] Ingress configured with rate limiting
- [ ] Pod disruption budgets set

## Example Files

The repository ships no Kubernetes manifests; the `docs-old/k8s/` directory
these links once pointed at no longer exists. The YAML on this page is the
example, and it is unverified — see the warning at the top.

## Next Steps

- [Docker Deployment](docker.md) - Container basics
- [Environment Variables](../getting-started/environment-variables.md) - Full configuration reference
- [Authentication Setup](auth/oidc-okta.md) - Configure SSO