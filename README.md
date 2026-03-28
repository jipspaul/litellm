# LiteLLM Proxy with GitHub Copilot — Podman Setup

A self-hosted [LiteLLM](https://docs.litellm.ai) AI Gateway configured for **GitHub Copilot**, with PostgreSQL, Prometheus, and Grafana — all running in rootless Podman containers.

## Stack

| Service    | Port  | Description                                 |
|------------|-------|---------------------------------------------|
| LiteLLM    | 4000  | OpenAI-compatible proxy + Admin UI at `/ui` |
| PostgreSQL | 5432  | Virtual keys, spend tracking, audit logs    |
| Prometheus | 9090  | Metrics scraper                             |
| Grafana    | 3000  | Dashboards (default login: admin/admin)     |

## Prerequisites

- [Podman](https://podman.io/) 4.x+
- [podman-compose](https://github.com/containers/podman-compose) (`pip install podman-compose`)
- A GitHub account with an active **GitHub Copilot** subscription

## Quick Start

### 1. Configure environment

```bash
cp .env.example .env
```

Edit `.env` and set strong values for `LITELLM_MASTER_KEY` and `LITELLM_SALT_KEY`:

```bash
# Generate secure keys
openssl rand -hex 32   # use output for LITELLM_MASTER_KEY
openssl rand -hex 32   # use output for LITELLM_SALT_KEY
```

### 2. Build and start

```bash
podman-compose up -d --build
```

### 3. Authenticate GitHub Copilot

GitHub Copilot uses OAuth device flow. On first request LiteLLM will display a
device code in the logs. Follow the instructions there to authorize:

```bash
podman-compose logs -f litellm
```

Visit the URL shown in the logs, enter the device code, and authorize. The token
is then stored in the `copilot-tokens` volume and reused automatically.

### 4. Test the proxy

From any machine on the network:

```bash
curl -X POST http://192.168.1.103:4000/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-change-me-in-production" \
  -d '{
    "model": "gpt-4",
    "messages": [{"role": "user", "content": "Hello!"}]
  }'
```

## Access Points

All services bind to `0.0.0.0` and are reachable on your LAN:

| Service    | URL                                   | Credentials                      |
|------------|---------------------------------------|----------------------------------|
| LiteLLM    | http://192.168.1.103:4000             | `Authorization: Bearer <master key>` |
| Admin UI   | http://192.168.1.103:4000/ui          | your `LITELLM_MASTER_KEY`        |
| Prometheus | http://192.168.1.103:9090             | —                                |
| Grafana    | http://192.168.1.103:3000             | admin / admin                    |

> **Note:** PostgreSQL (5432) is intentionally not exposed externally — it is
> only accessible within the container network. If you need external DB access,
> add `"0.0.0.0:5432:5432"` under `db.ports` in `podman-compose.yml`.

## Admin UI

Open [http://192.168.1.103:4000/ui](http://192.168.1.103:4000/ui) and log in with your
`LITELLM_MASTER_KEY`. From here you can:

- Create and manage virtual keys
- Set per-key rate limits and budgets
- View spend and usage logs

## Models

Defined in `litellm_config.yaml`. Models are routed through GitHub Copilot:

| Alias                  | Copilot Model                              |
|------------------------|--------------------------------------------|
| `gpt-4`                | `github_copilot/gpt-4`                     |
| `gpt-4o`               | `github_copilot/gpt-4o`                    |
| `claude-sonnet-4-5`    | `github_copilot/claude-sonnet-4-5`         |
| `text-embedding-3-small` | `github_copilot/text-embedding-3-small`  |
| `text-embedding-ada-002` | `github_copilot/text-embedding-ada-002`  |

Add more models by editing `litellm_config.yaml` and restarting:

```bash
podman-compose restart litellm
```

## Grafana

Open [http://192.168.1.103:3000](http://192.168.1.103:3000) (admin / admin by default).

Prometheus is pre-configured as a datasource. Add dashboards from
[Grafana Labs](https://grafana.com/grafana/dashboards/) or build your own using
the `litellm_*` metrics exposed at `http://192.168.1.103:4000/metrics`.

## Build the image standalone

```bash
podman build -t litellm-proxy .

# Run without compose (no DB — virtual keys disabled)
podman run -d \
  -p 0.0.0.0:4000:4000 \
  -v ./litellm_config.yaml:/app/config.yaml:ro,Z \
  -v copilot-tokens:/home/litellm/.config \
  -e LITELLM_MASTER_KEY=sk-my-key \
  litellm-proxy
```

## Stopping

```bash
podman-compose down          # stop containers, keep volumes
podman-compose down -v       # stop containers AND remove all data
```

## File Structure

```
.
├── Containerfile                          # Podman/Docker image definition
├── podman-compose.yml                     # Full stack definition
├── litellm_config.yaml                    # LiteLLM model config
├── prometheus.yml                         # Prometheus scrape config
├── .env.example                           # Environment variable template
└── grafana/
    └── provisioning/
        ├── datasources/prometheus.yml     # Auto-provisions Prometheus datasource
        └── dashboards/dashboard.yml       # Dashboard provider config
```
