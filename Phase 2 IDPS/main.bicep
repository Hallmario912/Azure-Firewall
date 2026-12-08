targetScope = 'resourceGroup'

param location string = resourceGroup().location
@description('Contents of an OpenSSH public key file.')
param sshPublicKey string
param adminUsername string = 'azureuser'
param vmSize string = 'Standard_D2s_v6'

var vmName = 'vm-p14'
var firewallSubnetName = 'AzureFirewallSubnet'
var workloadSubnetName = 'workload'
var workloadPrefix = '10.14.1.0/24'

resource hub 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-p14-hub'
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: ['10.14.0.0/24']
    }
    subnets: [
      {
        name: firewallSubnetName
        properties: {
          addressPrefix: '10.14.0.0/26'
        }
      }
    ]
  }
}

resource publicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-p14-firewall'
  location: location
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource policy 'Microsoft.Network/firewallPolicies@2024-05-01' = {
  name: 'afwp-p14'
  location: location
  properties: {
    sku: {
      tier: 'Premium'
    }
    intrusionDetection: {
      mode: 'Alert'
    }
  }
}

resource egress 'Microsoft.Network/firewallPolicies/ruleCollectionGroups@2024-05-01' = {
  parent: policy
  name: 'workload-egress'
  properties: {
    priority: 300
    ruleCollections: [
      {
        name: 'vm-agent'
        priority: 100
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        action: {
          type: 'Allow'
        }
        rules: [
          {
            name: 'allow-azure-vm-agent-https'
            ruleType: 'NetworkRule'
            ipProtocols: ['TCP']
            sourceAddresses: [workloadPrefix]
            destinationAddresses: ['AzureCloud']
            destinationPorts: ['443']
          }
        ]
      }
      {
        name: 'approved-web'
        priority: 200
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        action: {
          type: 'Allow'
        }
        rules: [
          {
            name: 'allow-approved-https'
            ruleType: 'ApplicationRule'
            sourceAddresses: [workloadPrefix]
            protocols: [
              {
                protocolType: 'Https'
                port: 443
              }
            ]
            targetFqdns: ['example.com']
          }
        ]
      }
    ]
  }
}

resource firewall 'Microsoft.Network/azureFirewalls@2024-05-01' = {
  name: 'afw-p14'
  location: location
  properties: {
    sku: {
      name: 'AZFW_VNet'
      tier: 'Premium'
    }
    firewallPolicy: {
      id: policy.id
    }
    ipConfigurations: [
      {
        name: 'primary'
        properties: {
          publicIPAddress: {
            id: publicIp.id
          }
          subnet: {
            id: resourceId('Microsoft.Network/virtualNetworks/subnets', hub.name, firewallSubnetName)
          }
        }
      }
    ]
  }
  dependsOn: [egress]
}

resource routeTable 'Microsoft.Network/routeTables@2024-05-01' = {
  name: 'rt-p14-workload'
  location: location
  properties: {
    routes: [
      {
        name: 'default-via-firewall'
        properties: {
          addressPrefix: '0.0.0.0/0'
          nextHopType: 'VirtualAppliance'
          nextHopIpAddress: firewall.properties.ipConfigurations![0].properties!.privateIPAddress
        }
      }
    ]
  }
}

resource spoke 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-p14-spoke'
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: [workloadPrefix]
    }
    subnets: [
      {
        name: workloadSubnetName
        properties: {
          addressPrefix: workloadPrefix
          defaultOutboundAccess: false
          routeTable: {
            id: routeTable.id
          }
        }
      }
    ]
  }
}

resource hubToSpoke 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = {
  parent: hub
  name: 'hub-to-spoke'
  properties: {
    remoteVirtualNetwork: {
      id: spoke.id
    }
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: true
  }
}

resource spokeToHub 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = {
  parent: spoke
  name: 'spoke-to-hub'
  properties: {
    remoteVirtualNetwork: {
      id: hub.id
    }
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: true
  }
  dependsOn: [hubToSpoke]
}

resource nic 'Microsoft.Network/networkInterfaces@2024-05-01' = {
  name: 'nic-p14'
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'primary'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: resourceId('Microsoft.Network/virtualNetworks/subnets', spoke.name, workloadSubnetName)
          }
        }
      }
    ]
  }
  dependsOn: [spokeToHub]
}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: vmName
  location: location
  properties: {
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    hardwareProfile: {
      vmSize: vmSize
    }
    osProfile: {
      computerName: vmName
      adminUsername: adminUsername
      linuxConfiguration: {
        disablePasswordAuthentication: true
        ssh: {
          publicKeys: [
            {
              path: '/home/${adminUsername}/.ssh/authorized_keys'
              keyData: sshPublicKey
            }
          ]
        }
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: '0001-com-ubuntu-server-jammy'
        sku: '22_04-lts-gen2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: 'Standard_LRS'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
        }
      ]
    }
  }
}

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'law-p14-${uniqueString(resourceGroup().id)}'
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

resource diagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'application-rule-logs'
  scope: firewall
  properties: {
    workspaceId: logs.id
    logAnalyticsDestinationType: 'Dedicated'
    logs: [
      {
        category: 'AZFWApplicationRule'
        enabled: true
      }
      {
        category: 'AZFWNetworkRule'
        enabled: true
      }
      {
        category: 'AZFWIdpsSignature'
        enabled: true
      }
      {
        category: 'AZFWThreatIntel'
        enabled: true
      }
    ]
  }
}

output firewallName string = firewall.name
output logWorkspaceName string = logs.name
output workloadVmName string = vm.name
