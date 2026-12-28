# Customer Support Agent – Amazon Bedrock AgentCore

This project demonstrates an AI customer support agent built with Amazon Bedrock AgentCore, supporting warranty checks, refunds, web search, memory, and policy-based access control.
It provides a local Flask chat frontend and infrastructure-as-code deployment for the AgentCore runtime, gateway, Cognito authentication, Lambda tools, and online evaluation.
It supports customer inquiries for products including wireless headphones, smart watches, laptop stands, and USB-C hubs.

**Tech stack:** Python, Strands Agents, Amazon Bedrock, AgentCore Runtime, AgentCore Gateway and Memory, AWS Lambda, Cognito, SSM, CloudFormation, CDK, Flask, MCP, AWS Distro for OpenTelemetry, and CloudWatch Omni.

## Architecture


```mermaid
flowchart LR
    User([User])

    subgraph Local["Local environment"]
        direction TB
        Flask["Flask chat server<br/>authenticates workshop user"]
        Browser["Browser chat UI"]
        Flask -- "serves page + JWT" --> Browser
    end

    subgraph Cloud["AWS Cloud"]
        direction LR

        subgraph RuntimeGroup["AgentCore Runtime"]
            direction TB
            RT["CustomerSupport agent<br/>CUSTOM_JWT authorizer<br/>local tools: get_return_policy()<br/>get_product_info()"]
            BR["Amazon Bedrock<br/>Claude model"]
            MEM[("AgentCore Memory<br/>SharedMemory")]
        end

        subgraph GatewayGroup["AgentCore Gateway"]
            direction TB
            GW["my-gateway-secure<br/>Cognito JWT authorizer<br/>MCP endpoint"]
            PE["SupportPolicyEngine<br/>Cedar · ENFORCE"]
            ID["AgentCore Identity"]
        end

        Cognito["Amazon Cognito<br/>user pool"]

        subgraph Targets["Gateway targets"]
            direction TB
            WS["WebSearch<br/>AWS-managed connector"]
            WebIndex["Amazon web index<br/>snippets, URLs, dates"]
            LambdaTargets["Lambda targets<br/>WarrantyCheck___check_warranty<br/>ProcessRefund___process_refund"]
            WS --> WebIndex
        end

        subgraph Monitoring["AgentCore observability"]
            direction TB
            OBS["AgentCore Observability"]
            EVAL["AgentCore Evaluations<br/>QualityMonitor · 100% sampling<br/>GoalSuccessRate · Correctness<br/>ToolSelectionAccuracy · Conciseness"]
            Omni["CloudWatch Omni"]
            OBS -- "evaluation traces / scores" --> EVAL
            OBS --> Omni
            EVAL --> Omni
        end
    end

    User --> Flask
    Flask -- "authenticate shared identity" --> Cognito
    Cognito -- "access token" --> Flask
    Browser -- "InvokeAgentRuntime<br/>prompt + session ID + bearer JWT" --> RT
    RT -- "streamed response (SSE)" --> Browser
    Invoke["agentcore invoke<br/>(alternative client)"] -- "prompt + session ID + bearer JWT" --> RT

    RT -- "ConverseStream" --> BR
    RT -- "read / recall facts and summaries<br/>write conversation events" --> MEM
    RT -- "tools/call over MCP<br/>forwards bearer JWT" --> GW
    GW -. "Cedar authorization check" .-> PE
    GW --> WS
    GW --> LambdaTargets
    Cognito -. "JWT issuer / authorizer config" .-> RT
    Cognito -. "JWT issuer / authorizer config" .-> GW
    Cognito -. "user pool identity" .-> ID
    RT -. "aws-opentelemetry-distro<br/>traces, logs, metrics" .-> OBS

    classDef agent fill:#f5edff,stroke:#8b5cf6,stroke-width:1.5px
    classDef aws fill:#f8fafc,stroke:#94a3b8,stroke-width:1px
    classDef monitor fill:#eef2ff,stroke:#6366f1,stroke-width:1.5px
    class RT,GW,PE agent
    class BR,MEM,ID,Cognito,WS,WebIndex,LambdaTargets aws
    class OBS,EVAL,Omni monitor
```



Request flow:
1. The local Flask frontend authenticates a shared workshop identity with Cognito, looks up the deployed runtime ARN, and renders the access token and ARN into the browser page. Flask does not proxy chat requests: the browser sends the prompt, session ID and bearer JWT directly to the runtime endpoint; the AgentCore CLI is an alternative client.
2. The runtime uses the token's subject as the Memory actor ID, falling back to email if the subject is absent. Its session manager loads relevant facts and summaries for that user.
3. The agent calls Bedrock and picks tools. Local tools answer return-policy and product questions. Warranty, refund and web-search tools are configured as gateway targets.
4. The runtime forwards the bearer JWT to the gateway. The configured policy engine runs in enforce mode, with policies for warranty checks and refunds under $100; the gateway then routes permitted tool calls to their targets.
5. The conversation is saved to Memory. The memory strategies extract facts and summaries asynchronously, which can take a couple of minutes.
6. The runtime streams the response back as server-sent events. The browser parses the SSE data chunks and renders them in the chat UI; `sse.jq` converts CLI output into plain text.
7. OpenTelemetry instrumentation (`aws-opentelemetry-distro`) sends runtime telemetry to AgentCore Observability, which is viewable in CloudWatch Omni. AgentCore online evaluations score interactions for goal success, correctness, tool selection, and conciseness.

The existing prerequisites stack supplies the Lambda functions and their SSM parameters. The policy statements reference a specific gateway ARN, so their effective behavior depends on the deployed gateway matching that configuration. The frontend is a workshop implementation using a shared identity, not per-user login.

## Resources

The Strands agent runs on AgentCore Runtime. Its runtime, memory, gateway and targets are declared in `agentcore\agentcore.json` and deployed through the CDK app in `agentcore\cdk`.

| Area | Resources | Ownership |
|------|-----------|-----------|
| Runtime | `CustomerSupport` agent (`app\CustomerSupport\main.py`, Python 3.14 code-zip runtime) | AgentCore CDK stack |
| Memory | `SharedMemory` (semantic and summarization strategies, 30-day expiry) | AgentCore CDK stack |
| Gateway | `my-gateway-secure`, with Cognito JWT authorization | AgentCore CDK stack |
| Observability | OpenTelemetry instrumentation (`aws-opentelemetry-distro`), AgentCore Observability, and CloudWatch Omni dashboard | Instrumentation: `app\CustomerSupport\pyproject.toml`; telemetry view: CloudWatch Omni |
| Warranty target | Existing `workshop-warranty-check` Lambda and `app\CustomerSupport\tool\warranty_schema.json` | Lambda: existing prerequisites stack; target: AgentCore CDK stack |
| Refund target | Existing `workshop-process-refund` Lambda and `app\CustomerSupport\tool\refund_schema.json` | Lambda: existing prerequisites stack; target: AgentCore CDK stack |
| Web search | `WebSearch` gateway connector | AgentCore CDK stack |
| Policy engine | `SupportPolicyEngine`, configured in enforce mode with warranty and refund policies | AgentCore CDK stack |
| Online evaluation | `QualityMonitor`, configured with four built-in evaluators and 100% sampling | AgentCore CDK stack |
| Frontend | Local Flask server and browser chat UI | `frontend\frontend.py` and `frontend\templates\index.html` |
| SSM parameters | Cognito configuration and Lambda ARNs | Existing prerequisites stack |

The runtime receives `MEMORY_SHAREDMEMORY_ID` and gateway discovery variables such as `AGENTCORE_GATEWAY_MY_GATEWAY_SECURE_URL` at deployment.

## Requirements

- An AWS account and Region with AgentCore available, an existing prerequisites stack, and credentials authorized for deployment.
- The Cognito user pool and warranty and refund Lambdas referenced in `agentcore\agentcore.json`. The existing prerequisites stack also provides SSM parameters; the current `prereqs-v2.yaml` defines Cognito and Cognito SSM parameters, not the Lambdas or Lambda ARN parameters.
- An existing CDK bootstrap stack and permission to assume its deployment, file-publishing and lookup roles, as needed. CloudFormation uses the bootstrap execution role. Asset publication also needs access to the bootstrap S3 bucket.
- AWS CLI v2, the `agentcore` CLI, Node.js, npm, Python 3.12+ and `uv`. Configure dependencies to resolve through organization-approved sources.
- Optional: `jq` for rendering streamed responses with `sse.jq`.

The runtime uses the configured Bedrock model (`global.anthropic.claude-sonnet-4-6`); the account must be able to invoke it.

## Deployment

From the project root, check the active account and deploy:

```powershell
aws sts get-caller-identity
aws cloudformation deploy `
  --template-file .\prereqs-v2.yaml `
  --stack-name CustomerSupportPrereqs `
  --region us-east-1 `
agentcore deploy --region us-east-1
agentcore status --region us-east-1
```

`agentcore deploy` builds and synthesizes the CDK stack, publishes assets to the bootstrap bucket, and deploys through CloudFormation. The default AgentCore target is created from the active AWS account and Region on first deploy. Prerequisites are not deployed by this command.

For another account or Region, review the target in `agentcore\aws-targets.json` and the Cognito discovery URL, allowed clients, Lambda ARNs and policy gateway ARNs in `agentcore\agentcore.json` before deploying. These values are environment-specific. The existing Lambda and Cognito resources must match the selected environment.

`.\build.ps1` is an alternative local build and synth step. `.\build.ps1 -Deploy` also deploys CDK, but its prerequisites deployment block is commented out. It runs `uv sync` and `npm install`; configure approved package sources first.

On Windows, if Node.js cannot validate the organization's TLS certificate, use the system trust store when supported by the installed Node.js version:

```powershell
$env:NODE_OPTIONS = '--use-system-ca'
```

If deployment reports an S3 `ListBucket` denial, have an AWS administrator review access to the bootstrap file-publishing role and bucket. `--skip-bootstrap` does not skip asset publication.

## Authentication and invocation

The runtime and gateway use Cognito `CUSTOM_JWT` authorization. Authenticate using an approved client for one of the configured Cognito app clients. The runtime forwards the bearer token to the gateway and derives the Memory actor ID from its claims, preferring `sub`; the old custom user ID header does not select the Memory actor.

The following illustrates the CLI options. `[COGNITO_ACCESS_TOKEN]` is a placeholder, not a credential; supply it through an approved secret mechanism. CLI arguments may be visible in process listings or command history, so use an approved client instead if that exposure is not permitted.

```powershell
$session = [guid]::NewGuid().ToString()
$payload = '{"prompt":"What is the return policy for electronics?"}'
agentcore invoke --runtime CustomerSupport --region us-east-1 `
  --payload $payload --session-id $session `
  --bearer-token '[COGNITO_ACCESS_TOKEN]' --json
```

For server-sent event output, pipe the JSON response to `jq -r -f .\sse.jq`. A request without an accepted token should be rejected by the deployed runtime. Local development does not automatically reproduce the deployed authorizer; do not treat a local invocation as an authentication test.

## Verification

- **Deployment:** Use `agentcore status --region us-east-1` to inspect the configured deployment target.
- **Warranty gateway:** Invoke the runtime with an accepted JWT and a prompt such as `Check the warranty for product PROD-003`. The gateway is configured to use the existing warranty Lambda.
- **Refund policy:** Verify authorized and rejected refund cases against the deployed gateway and policy configuration. The configured refund policy permits amounts below $100 for its specified gateway ARN.
- **Web search:** Ask for public troubleshooting information and inspect the response or runtime logs with `agentcore logs runtime --name CustomerSupport --since 10m`.
- **Memory:** With an accepted JWT, send a synthetic preference in one session. After asynchronous extraction, start a new session using the same identity and ask about that preference. Repeat with a different identity to check separation; changing the custom user ID header alone does not change the actor.
- **Prerequisites:** Inspect the existing stack and SSM parameter names without printing secret values. Cognito configuration parameters are under `/app/customersupport/agentcore`.

Memory extraction is asynchronous; an immediate follow-up may not yet see a newly recorded fact. If `MEMORY_SHAREDMEMORY_ID` is absent, the application logs a warning and runs without memory.

## Test with Authentication
aws cognito-idp admin-create-user \
--user-pool-id $COGNITO_POOL_ID \
--username workshopuser@example.com \
--temporary-password 'TempPass1!' \
--user-attributes Name=email,Value=workshopuser@example.com Name=email_verified,Value=true \
--message-action SUPPRESS \
--no-cli-pager

# Set a permanent password so the user is confirmed and ready to use
aws cognito-idp admin-set-user-password \
--user-pool-id $COGNITO_POOL_ID \
--username workshopuser@example.com \
--password 'WorkshopPass1!' \
--permanent \
--no-cli-pager

echo "User 'workshopuser@example.com' created and confirmed"

# Authenticate as the user and obtain a token: 

TOKEN=$(aws cognito-idp initiate-auth \
--auth-flow USER_PASSWORD_AUTH \
--client-id $COGNITO_WEB_CLIENT_ID \
--auth-parameters USERNAME=workshopuser@example.com,PASSWORD='WorkshopPass1!' \
--query 'AuthenticationResult.AccessToken' --output text)

if [ -n "$TOKEN" ] && [ "$TOKEN" != "None" ]; then echo "Token obtained successfully"; else echo "FAILED: no token. Check COGNITO_WEB_CLIENT_ID and the user's password."; fi

# Invoke the agent with bearer token
SESSION_3=$(python3 -c 'import uuid; print(uuid.uuid4())')
agentcore invoke --runtime CustomerSupport --payload "{\"prompt\": \"What's the return policy for electronics?\"}" \
--session-id $SESSION_3 --bearer-token "$TOKEN" --json | jq -r -f sse.jq

# Observability with Cloudwatch Omni
![img.png](images/img.png)

# Evaluation

agentcore eval ondemand evaluate \
--agent "$RUNTIME_ID" \
--evaluators Builtin.GoalSuccessRate Builtin.Correctness Builtin.Faithfulness Builtin.Conciseness \
--lookback-days 1


Sample response

{
"evaluatorArn": "arn:aws:bedrock-agentcore:::evaluator/Builtin.Faithfulness",
"evaluatorId": "Builtin.Faithfulness",
"evaluatorName": "Builtin.Faithfulness",
"context": {
"spanContext": {
"sessionId": "4e0608c1-bef2-4533-9ed5-5c54b39ab5cc",
"traceId": "6b31bccc11689c85686ebd5f740d731b"
}
},
"explanation": "The tool output for PROD-001 shows: product = Wireless Headphones, warranty_months = 12, status = active, expires = 2027-03-01. The assistant's response accurately reflects all these details: product name matches, status is reported as active, warranty duration is 12 months, and expiration date is correctly stated as March 1, 2027. No fabricated or conflicting information is present. The closing remarks about being covered and eligible for warranty service are reasonable inferences from an active warranty status, not factual conflicts. Overall, the response is fully faithful to the tool output.",
"value": 1,
"label": "Completely Yes",
"tokenUsage": {
"inputTokens": 882,
"outputTokens": 139,
"totalTokens": 1021
}
}

Cloud Watch Omni 

![img_7.png](images/img_7.png)

# Frontend Integration - Local Flask Server and Browser Chat UI

Run the frontend

COGNITO_POOL_ID=$(aws ssm get-parameter \
--name /app/customersupport/agentcore/pool_id \
--query 'Parameter.Value' --output text)

COGNITO_WEB_CLIENT_ID=$(aws ssm get-parameter \
--name /app/customersupport/agentcore/web_client_id \
--query 'Parameter.Value' --output text)

# Read what the web client allows today, so the update keeps it
SCOPES=($(aws cognito-idp describe-user-pool-client \
--user-pool-id $COGNITO_POOL_ID \
--client-id $COGNITO_WEB_CLIENT_ID \
--query 'UserPoolClient.AllowedOAuthScopes' --output text))
CALLBACKS=($(aws cognito-idp describe-user-pool-client \
--user-pool-id $COGNITO_POOL_ID \
--client-id $COGNITO_WEB_CLIENT_ID \
--query 'UserPoolClient.CallbackURLs' --output text))

aws cognito-idp update-user-pool-client \
--user-pool-id $COGNITO_POOL_ID \
--client-id $COGNITO_WEB_CLIENT_ID \
--explicit-auth-flows ALLOW_USER_PASSWORD_AUTH ALLOW_REFRESH_TOKEN_AUTH \
--supported-identity-providers COGNITO \
--allowed-o-auth-flows code \
--allowed-o-auth-scopes "${SCOPES[@]}" \
--allowed-o-auth-flows-user-pool-client \
--callback-urls "${CALLBACKS[@]}" \
--logout-urls "http://localhost:8501/" \
--no-cli-pager

# start the Flask server:
uv run --with flask --with boto3 python frontend/frontend.py


![img_1.png](images/img_1.png)

# Governing agent actions with policies : Policy Test

![img_5.png](images/img_5.png)

Results from Chat UI

![img_2.png](images/img_2.png)

Rejected

![img_3.png](images/img_3.png)


![img_4.png](images/img_4.png)

