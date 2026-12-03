pipeline {
    agent any

    options {
        timestamps()
        disableConcurrentBuilds()
        skipDefaultCheckout(true)
        timeout(time: 60, unit: 'MINUTES')
    }

    parameters {
        string(
            name: 'MODULES',
            defaultValue: 'just_todo',
            description: 'Comma-separated Odoo module names'
        )

        choice(
            name: 'ACTION',
            choices: ['INSTALL', 'UPGRADE'],
            description: 'Select INSTALL or UPGRADE'
        )
    }

    environment {
        GITHUB_CREDENTIALS     = 'github-credentials'
        DOCKERHUB_CREDENTIALS  = 'dockerhub-credentials-new'
        KUBECONFIG_CREDENTIALS = 'kubeconfig-odoo'

        GIT_REPOSITORY = 'https://github.com/kiran249/odoo18-custom-addons.git'
        GIT_BRANCH     = 'main'

        DOCKER_IMAGE = 'rkiranreddy0296/odoo18-custom-addons'

        K8S_NAMESPACE       = 'odoo18'
        POSTGRES_DEPLOYMENT = 'postgres'
        POSTGRES_POD_LABEL  = 'app=postgres'
        ODOO_DEPLOYMENT     = 'odoo'
        ODOO_CONTAINER      = 'odoo'

        DATABASE_NAME = 'test-db'
        DB_SECRET     = 'odoo-db-secret'

        K8S_JOB_NAME     = 'odoo-module-install'
        K8S_JOB_TEMPLATE = 'k8s/odoo-module-job.yaml'
        K8S_JOB_TIMEOUT_SECONDS = '1800'

        BACKUP_DIR = 'db-backup'
    }

    stages {

        stage('Checkout Source Code') {
            steps {
                echo 'Checking out source code from GitHub'

                checkout([
                    $class: 'GitSCM',
                    branches: [[name: "*/${GIT_BRANCH}"]],
                    userRemoteConfigs: [[
                        url: "${GIT_REPOSITORY}",
                        credentialsId: "${GITHUB_CREDENTIALS}"
                    ]]
                ])

                powershell '''
                    # Remove leftovers from earlier runs so old logs are never mistaken for new ones.
                    Remove-Item -Path "docker-build-*", "docker-push-*", "odoo-module-job.generated.yaml" `
                        -Force -ErrorAction SilentlyContinue

                    Write-Host "Repository checkout completed."
                    Write-Host "Workspace: $env:WORKSPACE"
                    Get-ChildItem
                '''
            }
        }

        stage('Validate Parameters') {
            steps {
                script {
                    def modules = params.MODULES.replaceAll(/\s+/, '')

                    if (!modules) {
                        error('MODULES parameter cannot be empty.')
                    }

                    if (!(modules ==~ /[a-zA-Z0-9_]+(,[a-zA-Z0-9_]+)*/)) {
                        error('Invalid module names. Use comma-separated names, for example: module_a,module_b')
                    }

                    env.MODULE_LIST = modules
                    env.ODOO_ACTION = params.ACTION == 'INSTALL' ? '-i' : '-u'
                    env.IMAGE_TAG   = "build-${BUILD_NUMBER}"
                    env.IMAGE_FULL  = "${DOCKER_IMAGE}:${env.IMAGE_TAG}"

                    echo "Modules: ${env.MODULE_LIST}"
                    echo "Action: ${env.ODOO_ACTION}"
                    echo "Image: ${env.IMAGE_FULL}"
                }

                powershell '''
                    $ErrorActionPreference = "Stop"

                    if (!(Test-Path "docker/Dockerfile")) {
                        throw "docker/Dockerfile not found."
                    }

                    if (!(Test-Path "custom-addons")) {
                        throw "custom-addons directory not found."
                    }

                    if (!(Test-Path $env:K8S_JOB_TEMPLATE)) {
                        throw "$env:K8S_JOB_TEMPLATE not found."
                    }

                    Write-Host "Required files validated."
                '''
            }
        }

        stage('Check Build Environment') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    docker --version
                    if ($LASTEXITCODE -ne 0) { throw "Docker is not available." }

                    kubectl version --client
                    if ($LASTEXITCODE -ne 0) { throw "kubectl is not available." }

                    git --version
                    if ($LASTEXITCODE -ne 0) { throw "Git is not available." }

                    Write-Host "Build environment validation successful."
                '''
            }
        }

        stage('Build Docker Image') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    $stdoutFile = Join-Path $env:WORKSPACE "docker-build-output.txt"
                    $stderrFile = Join-Path $env:WORKSPACE "docker-build-error.txt"

                    Remove-Item $stdoutFile, $stderrFile -Force -ErrorAction SilentlyContinue

                    # docker build writes progress to stderr, so capture it in files
                    # instead of letting PowerShell 5.1 treat it as an error.
                    $process = Start-Process `
                        -FilePath "docker" `
                        -ArgumentList @("build", "-t", $env:IMAGE_FULL, "-f", "docker/Dockerfile", ".") `
                        -NoNewWindow `
                        -Wait `
                        -PassThru `
                        -RedirectStandardOutput $stdoutFile `
                        -RedirectStandardError $stderrFile

                    if (Test-Path $stdoutFile) { Get-Content $stdoutFile }
                    if (Test-Path $stderrFile) { Get-Content $stderrFile }

                    if ($process.ExitCode -ne 0) {
                        throw "Docker image build failed."
                    }

                    docker image inspect $env:IMAGE_FULL --format "{{.Id}}"
                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker image inspection failed."
                    }

                    Write-Host "Docker image built successfully: $env:IMAGE_FULL"
                '''
            }
        }

        stage('Docker Hub Authentication') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: env.DOCKERHUB_CREDENTIALS,
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_TOKEN'
                    )
                ]) {
                    powershell '''
                        # "Continue" on purpose: under "Stop", PowerShell 5.1 turns docker's
                        # stderr warnings into errors even when the login succeeds.
                        $ErrorActionPreference = "Continue"

                        $user  = "$env:DOCKER_USER".Trim()
                        $token = "$env:DOCKER_TOKEN".Trim()

                        # Safe diagnostics: never prints the token itself.
                        Write-Host "Credential ID: $env:DOCKERHUB_CREDENTIALS"
                        Write-Host "Token length: $($token.Length)"
                        Write-Host "Token looks like a Docker PAT (dckr_pat_...): $($token.StartsWith('dckr_pat_'))"

                        if (-not $user) {
                            throw "DOCKER_USER is empty. Check the Jenkins credential."
                        }

                        if ($user -like '*@*') {
                            throw "DOCKER_USER is an email address. Use the Docker Hub username (rkiranreddy0296)."
                        }

                        if (-not $token) {
                            throw "DOCKER_TOKEN is empty. Check the Jenkins credential."
                        }

                        docker logout 2>&1 | Out-Null

                        $token | docker login --username $user --password-stdin 2>&1 |
                            ForEach-Object { Write-Host "$_" }

                        if ($LASTEXITCODE -ne 0) {
                            throw "Docker Hub authentication failed. Regenerate the PAT (Read & Write) and update credential '$env:DOCKERHUB_CREDENTIALS'."
                        }

                        Write-Host "Docker Hub authentication successful."
                    '''
                }
            }
        }

        stage('Push Docker Image') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    $stdoutFile = Join-Path $env:WORKSPACE "docker-push-output.txt"
                    $stderrFile = Join-Path $env:WORKSPACE "docker-push-error.txt"

                    Remove-Item $stdoutFile, $stderrFile -Force -ErrorAction SilentlyContinue

                    Write-Host "Pushing image: $env:IMAGE_FULL"

                    $process = Start-Process `
                        -FilePath "docker" `
                        -ArgumentList @("push", $env:IMAGE_FULL) `
                        -NoNewWindow `
                        -Wait `
                        -PassThru `
                        -RedirectStandardOutput $stdoutFile `
                        -RedirectStandardError $stderrFile

                    if (Test-Path $stdoutFile) { Get-Content $stdoutFile }
                    if (Test-Path $stderrFile) { Get-Content $stderrFile }

                    if ($process.ExitCode -ne 0) {
                        throw "Docker image push failed. Check that the PAT has Read & Write scope."
                    }

                    Write-Host "Docker image successfully pushed to Docker Hub."
                '''
            }
        }

        stage('Kubernetes Backup and Module Deployment') {
            steps {
                withCredentials([
                    file(
                        credentialsId: env.KUBECONFIG_CREDENTIALS,
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    powershell '''
                        $ErrorActionPreference = "Stop"
                        $env:KUBECONFIG = $env:KUBECONFIG_FILE
                        Set-Location $env:WORKSPACE

                        # Runs kubectl and streams its output. kubectl warnings on stderr
                        # do not stop the script; only a non-zero exit code does.
                        function Invoke-Kubectl {
                            param([Parameter(Mandatory = $true)][string[]]$KubectlArgs)

                            $previous = $ErrorActionPreference
                            $ErrorActionPreference = "Continue"
                            try {
                                & kubectl @KubectlArgs 2>&1 | ForEach-Object { Write-Host "$_" }
                                $code = $LASTEXITCODE
                            }
                            finally {
                                $ErrorActionPreference = $previous
                            }

                            if ($code -ne 0) {
                                throw "kubectl command failed (exit $code): kubectl $($KubectlArgs -join ' ')"
                            }
                        }

                        # Runs kubectl and returns its stdout as a trimmed string.
                        function Get-KubectlOutput {
                            param([Parameter(Mandatory = $true)][string[]]$KubectlArgs)

                            $previous = $ErrorActionPreference
                            $ErrorActionPreference = "Continue"
                            try {
                                $all  = & kubectl @KubectlArgs 2>&1
                                $code = $LASTEXITCODE
                            }
                            finally {
                                $ErrorActionPreference = $previous
                            }

                            $stdout = @($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
                            $stderr = @($all | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })

                            if ($code -ne 0) {
                                throw "kubectl command failed (exit $code): kubectl $($KubectlArgs -join ' ') :: $($stderr -join ' ')"
                            }

                            return (($stdout | Out-String).Trim())
                        }

                        # ---------- Pre-flight checks ----------

                        Write-Host "Checking Kubernetes context..."
                        Invoke-Kubectl @("config", "current-context")
                        Invoke-Kubectl @("get", "namespace", $env:K8S_NAMESPACE)

                        Write-Host "Checking PostgreSQL and Odoo deployments..."
                        Invoke-Kubectl @("get", "deployment", $env:POSTGRES_DEPLOYMENT, "-n", $env:K8S_NAMESPACE)
                        Invoke-Kubectl @("get", "deployment", $env:ODOO_DEPLOYMENT, "-n", $env:K8S_NAMESPACE)

                        # Fail now, before anything is scaled down, if 'kubectl set image' would fail later.
                        $containerNames = Get-KubectlOutput @(
                            "get", "deployment", $env:ODOO_DEPLOYMENT,
                            "-n", $env:K8S_NAMESPACE,
                            "-o", "jsonpath={.spec.template.spec.containers[*].name}"
                        )

                        if (($containerNames -split '\\s+') -notcontains $env:ODOO_CONTAINER) {
                            throw "Container '$env:ODOO_CONTAINER' not found in deployment '$env:ODOO_DEPLOYMENT'. Found: $containerNames. Update ODOO_CONTAINER."
                        }

                        Write-Host "Checking PostgreSQL Secret..."
                        Invoke-Kubectl @("get", "secret", $env:DB_SECRET, "-n", $env:K8S_NAMESPACE)

                        $dbUserEncoded = Get-KubectlOutput @(
                            "get", "secret", $env:DB_SECRET,
                            "-n", $env:K8S_NAMESPACE,
                            "-o", "jsonpath={.data.POSTGRES_USER}"
                        )

                        if (!$dbUserEncoded) {
                            throw "POSTGRES_USER not found in Kubernetes Secret '$env:DB_SECRET'."
                        }

                        $dbUser = [System.Text.Encoding]::UTF8.GetString(
                            [System.Convert]::FromBase64String($dbUserEncoded)
                        )

                        Write-Host "PostgreSQL username retrieved."

                        $postgresPod = Get-KubectlOutput @(
                            "get", "pods",
                            "-n", $env:K8S_NAMESPACE,
                            "-l", $env:POSTGRES_POD_LABEL,
                            "--field-selector=status.phase=Running",
                            "-o", "jsonpath={.items[0].metadata.name}"
                        )

                        if (!$postgresPod) {
                            throw "No running PostgreSQL pod found with label '$env:POSTGRES_POD_LABEL'."
                        }

                        Write-Host "PostgreSQL pod: $postgresPod"

                        # ---------- Database backup ----------

                        New-Item -ItemType Directory -Path $env:BACKUP_DIR -Force | Out-Null

                        $backupFileName = "odoo-$($env:BUILD_NUMBER).dump"
                        $remoteBackup   = "/tmp/$backupFileName"

                        # Relative path on purpose: kubectl cp misreads "C:\\..." as "pod:path".
                        $localBackupRelative = "$($env:BACKUP_DIR)/$backupFileName"
                        $localBackup = Join-Path $env:WORKSPACE $localBackupRelative

                        Write-Host "Creating PostgreSQL backup..."

                        $dumpCommand = "pg_dump -U '$dbUser' -d '$env:DATABASE_NAME' -Fc -f '$remoteBackup'"

                        Invoke-Kubectl @(
                            "exec", $postgresPod,
                            "-n", $env:K8S_NAMESPACE,
                            "--", "sh", "-c", $dumpCommand
                        )

                        $scaledDown = $false
                        $originalReplicas = 1

                        try {
                            Write-Host "Copying backup to Jenkins workspace..."

                            Invoke-Kubectl @(
                                "cp",
                                "$($env:K8S_NAMESPACE)/$($postgresPod):$remoteBackup",
                                $localBackupRelative
                            )

                            if (!(Test-Path $localBackup)) {
                                throw "Database backup was not copied to the workspace."
                            }

                            $backupBytes = [System.IO.File]::ReadAllBytes($localBackup)

                            if (
                                $backupBytes.Length -lt 5 -or
                                [System.Text.Encoding]::ASCII.GetString($backupBytes, 0, 5) -ne "PGDMP"
                            ) {
                                throw "PostgreSQL backup is not a valid custom-format dump."
                            }

                            Write-Host "Database backup completed: $localBackup ($($backupBytes.Length) bytes)"

                            # ---------- Module install / upgrade ----------

                            $replicaText = Get-KubectlOutput @(
                                "get", "deployment", $env:ODOO_DEPLOYMENT,
                                "-n", $env:K8S_NAMESPACE,
                                "-o", "jsonpath={.spec.replicas}"
                            )

                            if (!$replicaText) {
                                throw "Could not read Odoo replica count."
                            }

                            $originalReplicas = [int]$replicaText

                            Write-Host "Scaling Odoo deployment to zero (was $originalReplicas)..."

                            Invoke-Kubectl @(
                                "scale", "deployment", $env:ODOO_DEPLOYMENT,
                                "--replicas=0",
                                "-n", $env:K8S_NAMESPACE
                            )

                            $scaledDown = $true

                            Invoke-Kubectl @(
                                "rollout", "status", "deployment", $env:ODOO_DEPLOYMENT,
                                "-n", $env:K8S_NAMESPACE,
                                "--timeout=180s"
                            )

                            # Generate the Job manifest.
                            $jobTemplate = Get-Content $env:K8S_JOB_TEMPLATE -Raw

                            $jobManifest = $jobTemplate.
                                Replace("IMAGE_PLACEHOLDER", $env:IMAGE_FULL).
                                Replace("__MODULE_ACTION__", $env:ODOO_ACTION).
                                Replace("__MODULES__", $env:MODULE_LIST)

                            $generatedJob = Join-Path $env:WORKSPACE "odoo-module-job.generated.yaml"

                            # UTF-8 without BOM, so kubectl parses the YAML cleanly.
                            [System.IO.File]::WriteAllText(
                                $generatedJob,
                                $jobManifest,
                                (New-Object System.Text.UTF8Encoding $false)
                            )

                            Write-Host "Deleting previous module Job if present..."

                            Invoke-Kubectl @(
                                "delete", "job", $env:K8S_JOB_NAME,
                                "-n", $env:K8S_NAMESPACE,
                                "--ignore-not-found=true",
                                "--wait=true"
                            )

                            Write-Host "Creating new Odoo module Job..."

                            Invoke-Kubectl @("apply", "-f", $generatedJob, "-n", $env:K8S_NAMESPACE)

                            # Poll the Job so a failure stops the build immediately
                            # instead of waiting for the full timeout.
                            Write-Host "Waiting for Odoo module Job..."

                            $deadline = (Get-Date).AddSeconds([int]$env:K8S_JOB_TIMEOUT_SECONDS)
                            $jobResult = $null

                            while ($true) {
                                $jobJson = Get-KubectlOutput @(
                                    "get", "job", $env:K8S_JOB_NAME,
                                    "-n", $env:K8S_NAMESPACE,
                                    "-o", "json"
                                )

                                $job = $jobJson | ConvertFrom-Json
                                $conditions = @($job.status.conditions | Where-Object { $_ -ne $null })

                                if ($conditions | Where-Object { $_.type -eq "Complete" -and $_.status -eq "True" }) {
                                    $jobResult = "Complete"
                                    break
                                }

                                if ($conditions | Where-Object { $_.type -eq "Failed" -and $_.status -eq "True" }) {
                                    $jobResult = "Failed"
                                    break
                                }

                                if ((Get-Date) -gt $deadline) {
                                    $jobResult = "Timeout"
                                    break
                                }

                                Write-Host "Job still running... (active: $($job.status.active), failed attempts: $($job.status.failed))"
                                Start-Sleep -Seconds 15
                            }

                            Write-Host "Odoo module Job logs:"

                            $previous = $ErrorActionPreference
                            $ErrorActionPreference = "Continue"
                            & kubectl logs "job/$($env:K8S_JOB_NAME)" -n $env:K8S_NAMESPACE --tail=500 2>&1 |
                                ForEach-Object { Write-Host "$_" }
                            $ErrorActionPreference = $previous

                            if ($jobResult -ne "Complete") {
                                throw "Odoo module Job did not complete. Result: $jobResult. Odoo keeps its previous image; backup: $localBackup"
                            }

                            Write-Host "Updating Odoo Deployment image..."

                            Invoke-Kubectl @(
                                "set", "image",
                                "deployment/$($env:ODOO_DEPLOYMENT)",
                                "$($env:ODOO_CONTAINER)=$($env:IMAGE_FULL)",
                                "-n", $env:K8S_NAMESPACE
                            )

                            Write-Host "Odoo module deployment completed."
                        }
                        finally {
                            if ($scaledDown) {
                                Write-Host "Restoring Odoo replicas: $originalReplicas"

                                $previous = $ErrorActionPreference
                                $ErrorActionPreference = "Continue"

                                & kubectl scale deployment $env:ODOO_DEPLOYMENT `
                                    "--replicas=$originalReplicas" `
                                    -n $env:K8S_NAMESPACE 2>&1 | ForEach-Object { Write-Host "$_" }

                                if ($LASTEXITCODE -ne 0) {
                                    Write-Host "WARNING: Odoo replica restoration failed. Restore manually to $originalReplicas."
                                }

                                $ErrorActionPreference = $previous
                            }

                            Write-Host "Removing temporary remote backup..."

                            $previous = $ErrorActionPreference
                            $ErrorActionPreference = "Continue"

                            & kubectl exec $postgresPod -n $env:K8S_NAMESPACE -- rm -f $remoteBackup 2>&1 |
                                ForEach-Object { Write-Host "$_" }

                            if ($LASTEXITCODE -ne 0) {
                                Write-Host "WARNING: Remote backup cleanup failed."
                            }

                            $ErrorActionPreference = $previous
                        }
                    '''
                }
            }
        }

        stage('Verify Kubernetes Deployment') {
            steps {
                withCredentials([
                    file(
                        credentialsId: env.KUBECONFIG_CREDENTIALS,
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    powershell '''
                        $ErrorActionPreference = "Stop"
                        $env:KUBECONFIG = $env:KUBECONFIG_FILE

                        function Invoke-Kubectl {
                            param([Parameter(Mandatory = $true)][string[]]$KubectlArgs)

                            $previous = $ErrorActionPreference
                            $ErrorActionPreference = "Continue"
                            try {
                                & kubectl @KubectlArgs 2>&1 | ForEach-Object { Write-Host "$_" }
                                $code = $LASTEXITCODE
                            }
                            finally {
                                $ErrorActionPreference = $previous
                            }

                            if ($code -ne 0) {
                                throw "kubectl command failed (exit $code): kubectl $($KubectlArgs -join ' ')"
                            }
                        }

                        Write-Host "Checking Odoo deployment rollout..."
                        Invoke-Kubectl @(
                            "rollout", "status", "deployment/$($env:ODOO_DEPLOYMENT)",
                            "-n", $env:K8S_NAMESPACE,
                            "--timeout=300s"
                        )

                        Write-Host "Deployed image:"
                        Invoke-Kubectl @(
                            "get", "deployment", $env:ODOO_DEPLOYMENT,
                            "-n", $env:K8S_NAMESPACE,
                            "-o", "jsonpath={.spec.template.spec.containers[*].image}"
                        )
                        Write-Host ""

                        Write-Host "Deployment status:"
                        Invoke-Kubectl @("get", "deployments", "-n", $env:K8S_NAMESPACE)

                        Write-Host "Pod status:"
                        Invoke-Kubectl @("get", "pods", "-n", $env:K8S_NAMESPACE, "-o", "wide")

                        Write-Host "Module Job status:"
                        Invoke-Kubectl @("get", "job", $env:K8S_JOB_NAME, "-n", $env:K8S_NAMESPACE)

                        Write-Host "Kubernetes verification successful."
                    '''
                }
            }
        }
    }

    post {
        success {
            echo '=========================================='
            echo 'ODOO 18 CI/CD DEPLOYMENT SUCCESSFUL'
            echo '=========================================='

            echo "Docker Image: ${env.IMAGE_FULL}"
            echo "Modules: ${env.MODULE_LIST}"
            echo "Action: ${params.ACTION}"
            echo "Database: ${env.DATABASE_NAME}"
        }

        failure {
            echo '=========================================='
            echo 'ODOO 18 CI/CD DEPLOYMENT FAILED'
            echo '=========================================='

            echo 'Check the failed Jenkins stage and console output.'
        }

        always {
            archiveArtifacts(
                artifacts: 'db-backup/*.dump, docker-build-*.txt, docker-push-*.txt, odoo-module-job.generated.yaml',
                allowEmptyArchive: true
            )

            // Do not leave Docker Hub credentials stored on the Jenkins agent.
            powershell(
                returnStatus: true,
                script: '$ErrorActionPreference = "Continue"; docker logout 2>&1 | Out-Null'
            )

            echo 'Jenkins pipeline execution completed.'
        }
    }
}
