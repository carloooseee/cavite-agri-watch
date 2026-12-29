targetScope = 'resourceGroup'

@description('Azure region for all Cavite Agri-Watch resources.')
param location string = resourceGroup().location

@description('Deployment environment name (e.g., prod, staging).')
param environmentName string = 'prod'

@description('Short application prefix used for resource naming.')
param appName string = 'agriwatch'

@description('Custom domain served or proxied by the application.')
param customDomain string = 'www.agriwatch.site'

@description('Daily ingestion cap in GB for Log Analytics Workspace (zero-cost guardrail).')
param dailyQuotaGb string = '0.5'

@description('Email address receiving Azure Monitor alert notifications.')
param alertEmail string = 'alerts@agriwatch.site'

var uniqueSuffix = take(uniqueString(resourceGroup().id, appName, environmentName), 6)
var logAnalyticsName = 'log-${appName}-${environmentName}-${uniqueSuffix}'
var appInsightsName = 'appi-${appName}-${environmentName}-${uniqueSuffix}'
var appServicePlanName = 'asp-${appName}-${environmentName}-${uniqueSuffix}'
var webAppName = 'app-${appName}-${environmentName}-${uniqueSuffix}'
var actionGroupName = 'ag-${appName}-${environmentName}-${uniqueSuffix}'
var availabilityTestName = 'wt-${appName}-${environmentName}-${uniqueSuffix}'
var http5xxAlertName = 'alert-${appName}-http5xx-${environmentName}'
var latencyAlertName = 'alert-${appName}-latency-${environmentName}'

var commonTags = {
  project: 'cavite-agri-watch'
  environment: environmentName
  managedBy: 'bicep'
  costTier: 'free-tier'
}

resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: logAnalyticsName
  location: location
  tags: commonTags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
    workspaceCapping: {
      dailyQuotaGb: json(dailyQuotaGb)
    }
    publicNetworkAccessForIngestion: 'Enabled'
    publicNetworkAccessForQuery: 'Enabled'
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: appInsightsName
  location: location
  kind: 'web'
  tags: commonTags
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logAnalytics.id
    IngestionMode: 'LogAnalytics'
    RetentionInDays: 30
    publicNetworkAccessForIngestion: 'Enabled'
    publicNetworkAccessForQuery: 'Enabled'
  }
}

resource appServicePlan 'Microsoft.Web/serverfarms@2023-12-01' = {
  name: appServicePlanName
  location: location
  kind: 'linux'
  tags: commonTags
  sku: {
    name: 'F1'
    tier: 'Free'
    capacity: 1
  }
  properties: {
    reserved: true
  }
}

resource webApp 'Microsoft.Web/sites@2023-12-01' = {
  name: webAppName
  location: location
  kind: 'app,linux'
  tags: commonTags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: appServicePlan.id
    httpsOnly: true
    clientAffinityEnabled: false
    siteConfig: {
      linuxFxVersion: 'PYTHON|3.11'
      minTlsVersion: '1.2'
      ftpsState: 'Disabled'
      http20Enabled: true
      alwaysOn: false
      appSettings: [
        {
          name: 'APPLICATIONINSIGHTS_CONNECTION_STRING'
          value: appInsights.properties.ConnectionString
        }
        {
          name: 'ApplicationInsightsAgent_EXTENSION_VERSION'
          value: '~3'
        }
        {
          name: 'ENABLE_TELEMETRY_CACHE'
          value: 'true'
        }
        {
          name: 'ALLOWED_ORIGINS'
          value: 'https://${customDomain}'
        }
        {
          name: 'SCM_DO_BUILD_DURING_DEPLOYMENT'
          value: 'true'
        }
      ]
    }
  }
}

resource actionGroup 'Microsoft.Insights/actionGroups@2023-01-01' = {
  name: actionGroupName
  location: 'global'
  tags: commonTags
  properties: {
    groupShortName: 'agriwatch'
    enabled: true
    emailReceivers: [
      {
        name: 'AgriWatchOpsEmail'
        emailAddress: alertEmail
        useCommonAlertSchema: true
      }
    ]
  }
}

resource availabilityTest 'Microsoft.Insights/webtests@2022-06-15' = {
  name: availabilityTestName
  location: location
  kind: 'standard'
  tags: union(commonTags, {
    'hidden-link:${appInsights.id}': 'Resource'
  })
  properties: {
    SyntheticMonitorId: availabilityTestName
    Name: 'AgriWatch HTTPS Availability'
    Description: 'Standard 5-minute availability ping test for https://${customDomain}'
    Enabled: true
    Frequency: 300
    Timeout: 30
    Kind: 'standard'
    RetryEnabled: true
    Locations: [
      {
        Id: 'apac-hk-hkn-azr'
      }
      {
        Id: 'apac-sg-sin-azr'
      }
    ]
    Request: {
      RequestUrl: 'https://${customDomain}'
      HttpVerb: 'GET'
      ParseDependentRequests: false
    }
    ValidationRules: {
      ExpectedHttpStatusCode: 200
      SSLCheck: true
      SSLCertRemainingLifetimeCheck: 7
    }
  }
}

resource http5xxAlert 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: http5xxAlertName
  location: 'global'
  tags: commonTags
  properties: {
    description: 'Alert when HTTP 5xx server errors exceed 0 over a 5-minute window.'
    severity: 1
    enabled: true
    scopes: [
      webApp.id
    ]
    evaluationFrequency: 'PT1M'
    windowSize: 'PT5M'
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'Http5xxErrors'
          metricNamespace: 'Microsoft.Web/sites'
          metricName: 'Http5xx'
          operator: 'GreaterThan'
          threshold: 0
          timeAggregation: 'Total'
        }
      ]
    }
    actions: [
      {
        actionGroupId: actionGroup.id
      }
    ]
  }
}

resource responseTimeAlert 'Microsoft.Insights/metricAlerts@2018-03-01' = {
  name: latencyAlertName
  location: 'global'
  tags: commonTags
  properties: {
    description: 'Alert when Web App average response time exceeds 2 seconds over a 5-minute window.'
    severity: 2
    enabled: true
    scopes: [
      webApp.id
    ]
    evaluationFrequency: 'PT1M'
    windowSize: 'PT5M'
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allOf: [
        {
          criterionType: 'StaticThresholdCriterion'
          name: 'HighAverageResponseTime'
          metricNamespace: 'Microsoft.Web/sites'
          metricName: 'AverageResponseTime'
          operator: 'GreaterThan'
          threshold: 2
          timeAggregation: 'Average'
        }
      ]
    }
    actions: [
      {
        actionGroupId: actionGroup.id
      }
    ]
  }
}

output resourceGroupName string = resourceGroup().name
output deployedLocation string = location
output logAnalyticsWorkspaceId string = logAnalytics.id
output appInsightsName string = appInsights.name
output webAppName string = webApp.name
output webAppDefaultHostname string = webApp.properties.defaultHostName
output targetCustomDomain string = customDomain
output actionGroupId string = actionGroup.id
output availabilityTestName string = availabilityTest.name
