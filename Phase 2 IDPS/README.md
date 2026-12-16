![Azure Firewall Premium — Phase 2](../assets/Azure-Firewall-Premium-Phase-2.jpg)

# Project 14 – Phase 2 | Azure Firewall Premium IDPS

**Objective:** Validate intrusion detection, signature-level prevention, and service restoration through a controlled firewall policy change in an isolated Azure lab.

**Status:** Technical validation and resource cleanup verified.

## Results at a glance

I changed one IDPS signature from **Alert** to **Alert and Deny**. The same HTTP request went from **200 OK** to a **timeout**, and Log Analytics recorded a drop for that signature. After I switched back to **Alert**, the request returned **200 OK** again.

| Test | HTTP outcome | Bytes received | IDPS evidence |
|---|---|---:|---|
| Alert baseline | 200 OK | 68 | Alert |
| Alert and Deny | 15-second timeout | 0 | Drop |
| Rollback to Alert | 200 OK | 68 | Connectivity restored; fresh alert not separately verified |

## Architecture

```mermaid
flowchart LR
  subgraph Spoke[Workload spoke VNet]
    VM[vm-p14\n10.14.1.4]
  end
  subgraph Hub[Hub VNet]
    FW[Azure Firewall Premium\nafw-p14]
  end
  S[Python HTTP test server\nvm-idps-test – 10.14.0.68:8080]
  P[Firewall policy afwp-p14] -.-> FW
  VM <-->|Routed test traffic| FW
  FW <-->|TCP 8080| S
  FW --> LAW[Log Analytics workspace]
```

*Logical traffic flow; not a complete subnet or peering configuration diagram.*

**Tools:** Azure Firewall Premium, Firewall Policy, Azure Virtual Machines, virtual networks, user-defined routes, Azure CLI in PowerShell, Linux curl, Azure Monitor / Log Analytics and KQL.

## 1. Establish permitted connectivity

Added a network rule collection to permit the controlled TCP 8080 test traffic. Retested the Python HTTP endpoint and received HTTP 200 OK.

![Network rule collection](01-rule-collection.webp)

![Successful baseline](02-http-baseline.webp)

## 2. Test IDPS in Alert mode

Reviewed available EICAR-related signatures and prepared a harmless 68-byte EICAR antivirus test file on the Python HTTP server. The initial shell command encountered a quoting error; a corrected command and separate file-size verification resolved it.

![EICAR signature inventory](03-eicar-signatures.webp)

![File-size verification](04-file-verification.webp)

```powershell
az vm run-command invoke -g rg-p14-phase2 -n vm-p14 --command-id RunShellScript --scripts "curl -v --max-time 15 http://10.14.0.68:8080/eicar.txt"
```

The request succeeded with HTTP 200 OK and 68 bytes received.

![Allowed test transfer](05-alert-transfer.webp)

## 3. Investigate detection logs

```kusto
AZFWIdpsSignature
| where TimeGenerated > ago(30m)
| order by TimeGenerated desc
```

The observed alerts were for signature **2034636 — INFO Python SimpleHTTP ServerBanner**, not the EICAR signature. This confirmed inspection and logging of the Python HTTP server response. EICAR-specific detection was not demonstrated.

![IDPS alert results](06-idps-alerts.webp)

## 4. Implement a controlled prevention change

In `afwp-p14 → IDPS → Signature rules`, located signature 2034636 (low severity, Internal/Outbound, system-defined Alert). Overrode only this signature to **Alert and Deny** for the isolated test.

![Original signature mode](08-original-mode.webp)

![Signature override](09-deny-override.webp)

Repeated the identical curl command. The TCP connection established, but the HTTP response timed out after 15 seconds with zero bytes received (`curl: (28)`).

![Blocked HTTP response](10-blocked-transfer.webp)

## 5. Confirm enforcement in Log Analytics

```kusto
AZFWIdpsSignature
| where TimeGenerated > ago(30m)
| where tostring(SignatureId) == "2034636"
| order by TimeGenerated desc
```

The logs showed both `alert` and `drop` for signature 2034636, with response traffic from `10.14.0.68:8080` to `10.14.1.4`. This confirmed IDPS enforcement rather than relying on the timeout alone.

![Alert and drop evidence](11-alert-drop-logs.webp)

## 6. Rollback and validate service restoration

Changed the signature back to **Alert** and applied the policy. This restored the original behavior but retained an explicit override rather than removing it. Repeated the same connectivity test and received HTTP 200 OK and all 68 bytes.

![Rollback policy update](12-rollback-mode.webp)

![Restored HTTP connectivity](13-restored-transfer.webp)

## 7. Resource cleanup

Reviewed the 14 resources in the dedicated lab resource group before initiating deletion.

```powershell
az resource list -g rg-p14-phase2 -o table
az group delete --name rg-p14-phase2
az group exists --name rg-p14-phase2
```

Final verification returned `false`, confirming the lab resource group was deleted. A subsequent Azure portal inventory check showed no remaining Project 14 resources. Cleanup screenshots are not included in this repository yet.

![Resource group deletion verified](14%20resorce%20group%20delete%20and%20confirm.png)

## Key takeaways

- Validated signature-level Azure Firewall Premium IDPS behavior with controlled before/after testing.
- Correlated client-side results with firewall telemetry using KQL.
- Distinguished a network rule permitting a connection from IDPS blocking its response.
- Practiced troubleshooting, change implementation, rollback and service validation.
- Used a benign informational signature to demonstrate prevention without actual malware. Blocking this low-severity signature is a lab-specific test, not a general production recommendation.

## FinOps — controlled testing and cleanup

Firewall Premium and supporting VMs, public IP resources, traffic and Log Analytics can generate consumption charges. I kept testing scoped to a benign signature and verified deletion of the dedicated Phase 2 resource group after validation. The retrospective Project 14 cost recollection is approximately $4–$5 overall, with no verified phase-specific breakdown; see the [project-level cost note](../README.md#finops--cost-planning-and-resource-lifecycle). No separate Phase 2 cost or measured savings are claimed.
