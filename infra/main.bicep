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

var uniqueSuffix = take(uniqueString(resourceGroup().id, appName, environmentName), 6)
var logAnalyticsName = 'log-${appName}-${environmentName}-${uniqueSuffix}'
var appInsightsName = 'appi-${appName}-${environmentName}-${uniqueSuffix}'
var appServicePlanName = 'asp-${appName}-${environmentName}-${uniqueSuffix}'
var webAppName = 'app-${appName}-${environmentName}-${uniqueSuffix}'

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

output resourceGroupName string = resourceGroup().name
output deployedLocation string = location
output logAnalyticsWorkspaceId string = logAnalytics.id
output appInsightsName string = appInsights.name
output webAppName string = webApp.name
output webAppDefaultHostname string = webApp.properties.defaultHostName
output targetCustomDomain string = customDomain
