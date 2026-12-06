# YouTube A-Roll Script & Talking Points — KAgent 1.0.0 + Agent Substrate

Use this guide to record your **facecam A-roll** for the demo walkthrough. Each section includes the core talking points, a natural spoken draft you can adapt to your voice, and cues for where your screen recording (B-roll from `DEMO_RUNBOOK.md`) cuts in.

---

## 1. Hook (0:00 – 0:45) — *Full-screen facecam*

**Goal:** Immediately frame why KAgent 1.0.0 is a big shift for running AI agents on Kubernetes.

**Talking points:**
- Running AI agents on Kubernetes used to mean deploying a long-lived `Deployment` per agent — burning CPU and memory even while the agent is sitting idle waiting for a prompt or an LLM response.
- **KAgent 1.0.0** changes that by moving onto **Agent Substrate**: every conversation runs in its own isolated sandbox (**Actor**), spins up in milliseconds on a warm **WorkerPool**, and suspends back to **zero compute** the moment it goes idle.
- On top of that, credentials like your Gemini API key and GitHub token **never even enter the agent's container**.

**Sample A-roll draft:**
> "If you've ever deployed an AI agent on Kubernetes, you've probably noticed a huge problem: every agent sits there as a running Deployment, burning compute even when nobody's talking to it — and worse, you're usually stuffing API keys straight into environment variables inside the pod.
> Today, we're looking at **KAgent 1.0.0** running on **Agent Substrate**. We're going to spin up a full local demo stack on Kubernetes 1.37, connect it to **Gemini 2.5 Flash** and the **GitHub Remote MCP server**, inject our GitHub token at the network egress layer so the sandbox never sees it, pause a write action with **Human-in-the-Loop approval**, and watch the agent suspend right back down to zero active compute."

---

## 2. What Changed in KAgent 1.0.0 (0:45 – 2:00) — *Facecam + architecture diagram / slide overlay*

**Goal:** Explain the 3 big architectural concepts before touching the terminal.

### Concept A — Kubernetes 1.37+ & Agent Substrate (`ate-system`)
- **Why Kubernetes 1.37?** Agent Substrate relies on `PodCertificateRequest` and `ClusterTrustBundle` (`certificates.k8s.io/v1`), which went GA in Kubernetes 1.37, to give every sandbox strong cryptographic identity.
- Instead of 1 Deployment = 1 Agent, Substrate manages a pre-warmed **`WorkerPool`** (`kagent-default`) of gVisor-isolated sandboxes.
- Each chat session becomes a lightweight **`Actor`** that snapshots and suspends when idle, then resumes transparently when the next message arrives.

### Concept B — The New Resource Trio: `Harness` + `AgentTemplate` + `Agent`
- In older `0.x` versions of KAgent, everything was crammed into one monolithic `Agent` YAML.
- In **1.0.0 (`api.kagent.dev/v1alpha3`)**, behavior and infrastructure are cleanly separated:
  1. **`Harness`** (*how & where* it runs) — picks the runtime engine (`kagent`, `claude`, `codex`, or custom `byo`) and targets a Substrate `WorkerPool`.
  2. **`AgentTemplate`** (*what* the agent is) — portable behavior: system prompt, `ModelConfig` (Gemini 2.5 Flash), and MCP tool bindings.
  3. **`Agent`** (*the glue*) — pairs one `AgentTemplate` with one `Harness` and attaches `EgressPolicy` rules. Applying it automatically compiles an **`ActorTemplate`** in Agent Substrate.

### Concept C — Default-Deny Egress & Zero-Secret Sandboxes
- Agent Substrate blocks outbound internet traffic by default.
- KAgent automatically infers destinations needed by your LLM provider and MCP servers.
- With an **`EgressPolicy`**, the egress gateway injects `Authorization: Bearer <GITHUB_TOKEN>` on outbound HTTPS requests to `https://api.githubcopilot.com` — so even if a prompt injection compromised the sandbox, there is **no `GITHUB_TOKEN` or `GOOGLE_API_KEY` inside the container** to steal.

---

## 3. Demo Setup Walkthrough (2:00 – 3:30) — *Picture-in-picture facecam over editor & terminal*

**B-roll cue:** Walk through the repo structure (`cluster/`, `manifests/`, `scripts/setup.sh`).

**Talking points:**
- **Local cluster (`cluster/k3d-config.yaml` / `kind-config.yaml`):** Running Kubernetes `v1.37.0` locally in Docker. We verify `podcertificaterequests` and `clustertrustbundles` right after cluster creation.
- **Model & Egress (`manifests/01-model-and-egress.yaml`):**
  - `ModelConfig` configured for `provider: Gemini` and `model: gemini-2.5-flash`.
  - `EgressPolicy` (`github-mcp-egress`) targeting `https://api.githubcopilot.com`, pulling `token` from the `github-mcp-token` Secret and injecting it as `Authorization: Bearer ...`.
- **GitHub MCP (`manifests/02-github-mcp.yaml`):**
  - `RemoteMCPServer` (`github-mcp`) pointing to GitHub's official remote MCP endpoint (`https://api.githubcopilot.com/mcp/`) over `STREAMABLE_HTTP` — notice there are zero credentials in this file.
- **Agent Trio (`manifests/03-agent.yaml`):**
  - `Harness` -> built-in `kagent` runtime on `workerPoolRef: kagent-default`.
  - `AgentTemplate` -> "GitHub Repo Triage & DevOps Assistant" with two tool bindings on `github-mcp`:
    - **Auto-approved read-only tools:** `list_issues`, `get_issue`, `list_pull_requests`, `get_file_contents`.
    - **Human-in-the-Loop write tool:** `add_issue_comment` with `requireApproval: true`.
  - `Agent` -> wires the template, harness, and `egressPolicyRefs: [github-mcp-egress]`.

**Sample A-roll draft:**
> "Look at `03-agent.yaml` — this is my favorite part of the 1.0 API. We split the GitHub MCP tools into two bindings: read-only tools like `list_issues` and `get_file_contents` can run automatically, while `add_issue_comment` has `requireApproval: true`. That gives us a native Human-in-the-Loop checkpoint right in the Kubernetes manifest, without writing a single line of orchestration code."

---

## 4. Live Demo — The 4 "Aha!" Moments (3:30 – 7:00) — *PiP facecam + split screen (KAgent UI + `kubectl` watch)*

**B-roll cue:** Run `kubectl get actortemplates,actors,workerpools -A`, verify zero secrets in `ActorTemplate`, then open KAgent UI on `localhost:8080` next to `kubectl get actors -A -w`.

### Moment 1 — Zero Compute Before Traffic & Zero Plaintext Secrets
- Point to the terminal: `github-triage-agent` is `READY=True`, `ActorTemplate` is compiled, `WorkerPool` is warm — and there are **zero active `Actor` instances**.
- Point to the grep check: neither `GOOGLE_API_KEY` nor `GITHUB_TOKEN` appears anywhere in the `ActorTemplate` spec.

### Moment 2 — Actor Spin-Up + Authenticated GitHub MCP Call
- **Action:** Send Prompt 1 (*"Inspect `kagent-dev/kagent`: list the 5 most recent open issues and inspect `README.md`. Give me a brief triage summary."*).
- **What to narrate:**
  - Watch the terminal on the side: an `Actor` immediately spins up on `kagent-default` for this session.
  - The agent calls `list_issues` and `get_file_contents` via `github-mcp`.
  - The egress gateway silently attaches `Authorization: Bearer <GITHUB_TOKEN>` on the way out to `api.githubcopilot.com`, and Gemini 2.5 Flash returns a grounded triage summary citing real issue numbers.

### Moment 3 — Human-in-the-Loop (`requireApproval: true`) Pause & Reject
- **Action:** Send Prompt 2 (*"Draft a helpful triage comment for the top open issue and post it using `add_issue_comment`."*).
- **What to narrate:**
  - Execution immediately **pauses** before touching GitHub.
  - The KAgent UI surfaces an **Approve / Reject** card showing the exact tool and arguments the LLM wants to send.
  - Click **Reject** with a reason (*"Dry-run demo only — do not post to upstream"*).
  - Highlight how KAgent feeds that rejection reason straight back into Gemini's context so the agent adapts cleanly instead of crashing.

### Moment 4 — Idle Auto-Suspend Back to Zero Compute
- **Action:** Wait ~30–60 seconds and look back at `kubectl get actors -A -w`.
- **What to narrate:**
  - The `Actor` snapshots its state and suspends back to **zero active compute**.
  - Unlike a Kubernetes Deployment sitting at 1 replica 24/7, you only pay for compute while the agent is actually thinking or running tools — and if you send another message in the same thread, it resumes right where it left off.

---

## 5. Wrap-Up & Takeaways (7:00 – 8:00) — *Full-screen facecam*

**Talking points (recap the 4 wins):**
1. **Scale-to-zero per-conversation sandboxes** via Agent Substrate (`Actor` + `WorkerPool`) instead of idle Deployments.
2. **Clean separation of concerns** (`Harness` for platform engineers, `AgentTemplate` for AI/app teams, `Agent` to bind them).
3. **Gateway-injected credentials (`EgressPolicy`)** so secrets never touch the agent sandbox.
4. **Declarative Human-in-the-Loop (`requireApproval: true`)** for safe write operations on real tools like GitHub MCP.

**Sample A-roll outro:**
> "And that's KAgent 1.0.0 on Agent Substrate running completely locally. Everything you saw — the Kubernetes 1.37 cluster configs, the `api.kagent.dev/v1alpha3` manifests, the setup script, and the exact runbook — is linked in the description so you can run it yourself in a few minutes. If you want to see a follow-up where we swap the `Harness` to run a custom runtime or connect multiple agents together, drop a comment below — and I'll see you in the next one."

---

## Quick Recording Checklist
- [ ] Export `GOOGLE_API_KEY` and `GITHUB_TOKEN` (never print them on screen!).
- [ ] Run `./scripts/setup.sh` beforehand (or record it sped up for B-roll).
- [ ] Keep two clean terminals ready: one for `kubectl port-forward -n kagent svc/kagent-ui 8080:8080`, one for `kubectl get actors -A -w` with large font size.
- [ ] Remember to click **Reject** (not Approve) when testing `add_issue_comment` against `kagent-dev/kagent`!
