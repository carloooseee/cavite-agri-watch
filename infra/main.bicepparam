using './main.bicep'

param location = 'eastasia'
param environmentName = 'prod'
param appName = 'agriwatch'
param customDomain = 'www.agriwatch.site'
param dailyQuotaGb = '0.5'
param alertEmail = 'alerts@agriwatch.site'
