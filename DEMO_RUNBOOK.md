# KAgent 1.0.0 + Agent Substrate — Live Demo Runbook

This runbook walks through the full **KAgent 1.0.0** + **Agent Substrate** (`ate-system`) local demo stack designed for a live terminal & UI walkthrough.

---

## 0. Prerequisites & Bootstrap

Ensure Docker is running and export your API credentials:

```bash
export GOOGLE_API_KEY="your-google-ai-studio-api-key"
export GITHUB_TOKEN="ghp_your_github_pat"
```

Run the idempotent setup script (uses `k3d` with `rancher/k3s:v1.37.0-k3s1` by default, or falls back to `kind` with `kindest/node:v1.37.0`):

```bash
./scripts/setup.sh
```

> **Tip:** To force `kind` explicitly:
> ```bash
> CLUSTER_PROVIDER=kind ./scripts/setup.sh
> ```

---

## 1. Verify Kubernetes 1.37+ APIs & Control Plane

Confirm that Kubernetes 1.37+ `certificates.k8s.io/v1` APIs required by Agent Substrate are GA and active:

```bash
kubectl api-resources --api-group=certificates.k8s.io
```

Expected output includes both `clustertrustbundles` and `podcertificaterequests`.

Inspect the KAgent control plane and Agent Substrate (`ate-system`) pods:

```bash
kubectl get pods -n kagent
kubectl get pods -n ate-system
```

---

## 2. Inspect KAgent 1.0.0 Resources & Generated Substrate Resources

### KAgent 1.0.0 (`api.kagent.dev/v1alpha3`) resources

```bash
kubectl get agents,agenttemplates,harnesses,modelconfigs,remotemcpservers,egresspolicies -n kagent
```

Confirm `agent/github-triage-agent` reports `READY=True`.

### Agent Substrate resources (`ActorTemplate`, `WorkerPool`, `Actor`)

Pairing `Harness` + `AgentTemplate` via `Agent` automatically compiles an `ActorTemplate` in Agent Substrate:

```bash
kubectl get actortemplates,actors,workerpools -A
```

Notice that before any conversation starts:
- `workerpool/kagent-default` is `Ready` with warm sandbox workers.
- `actortemplate` for `github-triage-agent` is present.
- There are **0 running `Actor` instances** consuming compute.

---

## 3. Verify Zero-Secret Exposure in the Sandbox

Confirm that `GOOGLE_API_KEY` and `GITHUB_TOKEN` are **not** embedded in the `AgentTemplate`, `Harness`, or `ActorTemplate` specs (they are injected at the Agent Substrate egress gateway via `ModelConfig` and `EgressPolicy`):

```bash
kubectl get actortemplate -A -o yaml | grep -E "GOOGLE_API_KEY|GITHUB_TOKEN|ghp_" || echo "Clean: no plaintext secrets in ActorTemplate"
```

Inspect the `EgressPolicy` that injects `Authorization: Bearer <GITHUB_TOKEN>` on outbound HTTPS requests to `https://api.githubcopilot.com`:

```bash
kubectl describe egresspolicy github-mcp-egress -n kagent
```

---

## 4. Open the KAgent UI

In a dedicated terminal tab, port-forward the KAgent UI service:

```bash
kubectl port-forward -n kagent svc/kagent-ui 8080:8080
```

Open **http://localhost:8080** in your browser and select **`github-triage-agent`**.

---

## 5. Watch Agent Substrate Lifecycle in Real Time

In a second terminal tab, start a live watch on Substrate `Actor` resources so viewers can see spin-up, pause/snapshot, and auto-suspend back to zero:

```bash
kubectl get actors -A -w
```

---

## 6. Run the Live Walkthrough Prompts

### Scene A — Actor Spin-Up + Authenticated GitHub MCP Tool Calls

Send this prompt in the KAgent UI to `github-triage-agent`:

> **Prompt 1 (Read-Only Triage):**
> *"Inspect the `kagent-dev/kagent` repository: list the 5 most recent open issues and inspect the root `README.md`. Give me a brief triage summary."*

**What to point out on screen:**
1. **Actor Spin-Up:** In the `kubectl get actors -A -w` terminal, a new `Actor` spins up on `workerpool/kagent-default` for this conversation session.
2. **GitHub MCP + EgressPolicy Auth:** The agent invokes `list_issues` and `get_file_contents` against `https://api.githubcopilot.com/mcp/`. The Agent Substrate egress gateway injects `Authorization: Bearer <GITHUB_TOKEN>` on the fly—the sandbox never sees the token.
3. **Gemini 2.5 Flash Reasoning:** The agent synthesizes the open issues and `README.md` into a structured triage report.

### Scene B — Human-in-the-Loop (`requireApproval: true`) Pause & Snapshot

Now trigger the gated write tool (`add_issue_comment`):

> **Prompt 2 (HITL Gate):**
> *"Draft a helpful triage comment for the top open issue and post it using `add_issue_comment`."*

*(Use your own test repo/issue if you plan to click **Approve**; against `kagent-dev/kagent`, click **Reject** with a reason like `"Dry-run demo only — do not post to upstream"`!)*

**What to point out on screen:**
1. **Execution Pauses:** Because `add_issue_comment` is in the `requireApproval: true` tool binding on `AgentTemplate/github-triage-template`, execution halts and the KAgent UI displays an **Approve / Reject** prompt showing the exact tool arguments.
2. **Reject (or Approve) Flow:** Clicking **Reject** with a reason sends the feedback back to Gemini so the agent gracefully acknowledges the rejection and summarizes the drafted comment instead of mutating GitHub.

### Scene C — Idle Auto-Suspend Back to `0` Active Compute

Wait ~30–60 seconds after the turn completes and observe the `kubectl get actors -A -w` terminal (or run):

```bash
kubectl get actors,workerpools -A
```

**What to point out on screen:**
- The `Actor` transitions to a **suspended / snapshotted** state holding **0 active compute** while preserving conversation state.
- Sending a follow-up message in the same chat transparently resumes the `Actor` from its snapshot on any available worker in `kagent-default`.

---

## 7. Teardown

When finished recording, remove the local cluster cleanly:

```bash
./scripts/teardown.sh
```
