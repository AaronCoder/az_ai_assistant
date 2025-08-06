# ai_assistant

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Azure AI Agent Setting

### AZURE_AI_AGENTS_TOKEN

Get access token and setting environment variable.

```powershell
$accessToken = (az account get-access-token --resource 'https://ml.azure.com/' | ConvertFrom-Json).accessToken
$env:AZURE_AI_AGENTS_TOKEN = $accessToken

```

### Get discovery url

```powershell
az ml workspace show -n <ProjectName> --subscription <SubscriptionId> --resource-group <ResourceGroupName> --query discovery_url
```

### Azure AI Agents Service endpoint

https://`<HostName>`/agents/v1.0/subscriptions/`<AzureSubscriptionId>`/resourceGroups/`<ResourceGroup>`/providers/Microsoft.MachineLearningServices/workspaces/`<ProjectName>`

set environment variable.

```powershell
$env:AZURE_AI_AGENTS_ENDPOINT = "<endpoint>"
```

### Create an agent

```curl
curl $AZURE_AI_AGENTS_ENDPOINT/assistants?api-version=2024-12-01-preview \
  -H "Authorization: Bearer $AZURE_AI_AGENTS_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "instructions": "You are a helpful agent.",
    "name": "my-agent",
    "tools": [
        {
            "type": "code_interpreter",
            "parameters": {
                "language": "python"
            }
        },

        {
            "type": "bing_grounding",
            "bing_grounding": {
                "connections": [
                    {
                        "connection_id": "/subscriptions/<your-subscription-id>/resourceGroups/<your-resource-group>/providers/Microsoft.MachineLearningServices/workspaces/<your-project-name>/connections/<your-bing-connection-name>"
                    }
                ]
            }
        }
    ],
    "model": "gpt-4o"
  }'
```

curl $AZURE_AI_AGENTS_ENDPOINT/assistants?api-version=2024-12-01-preview
  -H "Authorization: Bearer $AZURE_AI_AGENTS_TOKEN"
  -H "Content-Type: application/json"
  -d '{
    "instructions": "你是用户的个人智能助手，可以帮助用户联网查询最新的资讯（例如天气查询）；可以检索知识库中的知识；可以回答用户你知道的所有问题；",
    "name": "My-AI-Agent",
    "tools": [],
    "model": "gpt-4o"
  }'
