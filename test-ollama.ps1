param([string]$BaseUrl = 'http://localhost:11434', [string]$Model = 'qwen3:4b')

$ErrorActionPreference = 'Stop'

$body = @{
    model = $Model
    messages = @(
        @{
            role = 'user'
            content = '/no_think Explain MLOps in one sentence.'
        }
    )
    stream = $false
    think = $false
    options = @{
        num_ctx = 4096
        num_predict = 256
        temperature = 0
    }
} | ConvertTo-Json -Depth 5

$params = @{
    Uri = "$BaseUrl/api/chat"
    Method = 'Post'
    ContentType = 'application/json'
    Body = $body
    TimeoutSec = 600
}

$response = Invoke-RestMethod @params

Write-Host "`nModel response:"
Write-Host $response.message.content

if ($response.eval_duration -gt 0) {
    $speed = $response.eval_count / ($response.eval_duration / 1e9)
    Write-Host ('Tokens/sec: {0:F2}' -f $speed)
}
Write-Host ('Total time: {0:F2} sec' -f ($response.total_duration / 1e9))
Write-Host ('Generated tokens: {0}' -f $response.eval_count)
Write-Host "Done reason:" $response.done_reason
Write-Host "Input tokens:" $response.prompt_eval_count
Write-Host "Model:" $response.model
