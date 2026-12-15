![Azure Firewall Premium — Phase 1](assets/Azure%20Firewall%20Premium_%20Phase%201.png)

# Project 14 — Azure Firewall Premium egress troubleshooting

I deployed a hub-and-spoke network with Bicep and investigated why a private Linux VM could not reach an approved HTTPS destination. I corrected the firewall policy source range and verified the result from the VM and in Azure Monitor.

## Lab design

| Component | Configuration |
| --- | --- |
| Region | East US 2 |
| Hub | Azure Firewall Premium with an attached firewall policy |
| Spoke | Private Ubuntu VM `vm-p14`, IP `10.14.1.4`, subnet `10.14.1.0/24` |
| Routing | The workload subnet’s default route points to the firewall’s private IP |
| Firewall diagnostics | Application rule events sent to the resource-specific `AZFWApplicationRule` table |
| Test path | Azure VM Run Command executed the same HTTPS probes before and after the fix |

![Successful firewall deployment and resource inventory](01-firewall-deployment.webp)

## Incident and root cause

The VM could not reach either test domain. Both curl probes returned HTTP `000` with exit code `35`. The firewall recorded both connections as denied because no rule matched.

![Baseline HTTPS probes fail for both domains](03-baseline-egress.webp)

The application rule for `example.com` used source CIDR `10.14.2.0/24`. The VM’s source address, `10.14.1.4`, belongs to `10.14.1.0/24`, so its connection did not match the allow rule.

![Original firewall source range alongside the actual workload subnet and VM address](05-source-subnet-mismatch.webp)

![Baseline firewall logs show both domains denied by default](06-baseline-firewall-denies.webp)

## Fix and verification

I updated the Bicep application rule to reference the existing `workloadPrefix` variable. I redeployed the policy and checked that the live allow rule used `10.14.1.0/24` for `example.com`.

![Live rule shows the workload source range for the approved destination](08-live-rule-corrected.webp)

| HTTPS destination | Baseline | After correction | Firewall decision after correction |
| --- | --- | --- | --- |
| `example.com` | HTTP `000`, curl exit `35` | HTTP `200`, curl exit `0` | Allow via `allow-approved-https` |
| `example.org` | HTTP `000`, curl exit `35` | HTTP `000`, curl exit `35` | Deny by default |

![Post-fix HTTPS results from the spoke VM](09-post-fix-egress.png)

![Post-fix application rule logs show the allow and deny decisions](10-post-fix-firewall-logs.webp)

## Cleanup

I deleted the dedicated firewall resource group, `rg-az104-p14-firewall`. Azure CLI returned `false` for `az group exists`, confirming cleanup.

![Azure CLI verifies that the firewall lab resource group no longer exists](11-cleanup-verified.webp)

## FinOps — cost planning and resource lifecycle

- Original planning estimate (December 2026): Azure Firewall Premium at approximately $1.75/hour, or $3.50 for two hours of firewall deployment, before supporting VM, public IP, traffic and log-ingestion charges. This is a historical estimate, not a current price quote or measured bill.
- Retrospective project cost: approximately **$4–$5**, based on my recollection of Project 14 spending; the exact billed amount and allocation between phases were not verified. This figure is not a separate charge for each phase.
- Cost control: limited the deployment to the validation window and verified deletion of the dedicated resource group. Preparing IaC and test commands locally before deployment is an opportunity to reduce future billable runtime; no savings have been measured.
