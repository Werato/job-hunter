param([string]$BaseUrl = "http://localhost:8090")


$body = @{
    messages = @(
        @{
            role = "user"
            content = "Explain MLOps in one sentence."
        }
    )
    stream = $false
    max_tokens = 256
    temperature = 0
} | ConvertTo-Json -Depth 10

$timer = [System.Diagnostics.Stopwatch]::StartNew()

$response = Invoke-RestMethod -Uri "$BaseUrl/v1/chat/completions" -Method Post -ContentType "application/json" -Body $body

$timer.Stop()

Write-Host "`nModel response:" -ForegroundColor Green
$response.choices[0].message.content

Write-Host "`nReasoning:" -ForegroundColor Yellow
$response.choices[0].message.reasoning_content

Write-Host "`nBenchmark:" -ForegroundColor Cyan
Write-Host "Tokens/sec:" $response.timings.predicted_per_second
Write-Host "Total time:" $timer.Elapsed.TotalSeconds
Write-Host "Input tokens:" $response.usage.prompt_tokens
Write-Host "Generated tokens:" $response.usage.completion_tokens
Write-Host "Finish reason:" $response.choices[0].finish_reason
