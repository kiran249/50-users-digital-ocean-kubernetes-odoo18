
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
            description: 'Comma-separated Odoo module technical names'
        )

        choice(
            name: 'ACTION',
            choices: ['INSTALL', 'UPGRADE'],
            description: 'INSTALL or UPGRADE Odoo modules'
        )
    }

    environment {
        GITHUB_CREDENTIALS = 'github-credentials'
        DOCKERHUB_CREDENTIALS = 'dockerhub-credentials'
        KUBECONFIG_CREDENTIALS = 'kubeconfig-odoo'

        DOCKER_IMAGE = 'rkiranreddy0296/odoo18-custom-addons'

        K8S_NAMESPACE = 'odoo18'
        POSTGRES_DEPLOYMENT = 'postgres'
        ODOO_DEPLOYMENT = 'odoo'

        DATABASE_NAME = 'test-db'
        DB_SECRET = 'odoo-db-secret'

        K8S_JOB_NAME = 'odoo-module-install'
        K8S_JOB_TEMPLATE = 'k8s/odoo-module-job.yaml'

        BACKUP_DIR = 'db-backup'
    }

    stages {

        // ==================================================
        // 1. CHECKOUT GITHUB
        // ==================================================

        stage('Checkout GitHub') {
            steps {
                checkout([
                    $class: 'GitSCM',
                    branches: [[name: '*/main']],
                    userRemoteConfigs: [[
                        url: 'https://github.com/kiran249/odoo18-custom-addons.git',
                        credentialsId: "${GITHUB_CREDENTIALS}"
                    ]]
                ])

                echo 'GitHub checkout completed'
            }
        }

        // ==================================================
        // 2. VALIDATE MODULES
        // ==================================================

        stage('Validate Modules') {
            steps {
                script {
                    def modules = params.MODULES.trim()

                    if (!modules) {
                        error('MODULES parameter cannot be empty')
                    }

                    if (!(modules ==~ /[a-zA-Z0-9_]+(,[a-zA-Z0-9_]+)*/)) {
                        error('Invalid module names. Use comma-separated names without spaces.')
                    }

                    env.MODULE_LIST = modules
                    env.ODOO_ACTION = params.ACTION == 'INSTALL' ? '-i' : '-u'
                    env.IMAGE_TAG = "build-${env.BUILD_NUMBER}"
                    env.IMAGE_FULL = "${env.DOCKER_IMAGE}:${env.IMAGE_TAG}"

                    echo "Modules: ${env.MODULE_LIST}"
                    echo "Action: ${params.ACTION}"
                    echo "Odoo action: ${env.ODOO_ACTION}"
                    echo "Docker image: ${env.IMAGE_FULL}"
                }
            }
        }

        // ==================================================
        // 3. CHECK WINDOWS ENVIRONMENT
        // ==================================================

        stage('Check Environment') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    foreach ($tool in @("docker", "kubectl", "git")) {
                        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
                            throw "$tool is not installed or unavailable in Jenkins PATH"
                        }

                        Write-Host "$tool is available"
                    }

                    docker --version
                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker verification failed"
                    }

                    kubectl version --client
                    if ($LASTEXITCODE -ne 0) {
                        throw "kubectl verification failed"
                    }

                    git --version
                    if ($LASTEXITCODE -ne 0) {
                        throw "Git verification failed"
                    }

                    Write-Host "Windows environment verification successful"
                '''
            }
        }

        // ==================================================
        // 4. BUILD DOCKER IMAGE
        // ==================================================

        stage('Build Docker Image') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    $root = $env:WORKSPACE
                    $dockerfile = Join-Path $root "Dockerfile"

                    Write-Host "Searching for Dockerfile"

                    if (!(Test-Path $dockerfile)) {
                        $dockerfile = Join-Path $root "docker/Dockerfile"
                    }

                    if (!(Test-Path $dockerfile)) {
                        throw "Dockerfile not found in root or docker folder"
                    }

                    Write-Host "Dockerfile: $dockerfile"
                    Write-Host "Build context: $root"
                    Write-Host "Image: $env:IMAGE_FULL"

                    $stdoutFile = Join-Path $root "docker-build-output.log"
                    $stderrFile = Join-Path $root "docker-build-error.log"

                    Remove-Item $stdoutFile, $stderrFile `
                        -Force -ErrorAction SilentlyContinue

                    $docker = (Get-Command docker.exe -ErrorAction Stop).Source

                    $argumentLine = 'build --progress=plain -t "' +
                        $env:IMAGE_FULL + '" -f "' +
                        $dockerfile + '" "' + $root + '"'

                    Write-Host "Starting Docker build"

                    $process = Start-Process `
                        -FilePath $docker `
                        -ArgumentList $argumentLine `
                        -WorkingDirectory $root `
                        -NoNewWindow `
                        -Wait `
                        -PassThru `
                        -RedirectStandardOutput $stdoutFile `
                        -RedirectStandardError $stderrFile

                    if (Test-Path $stdoutFile) {
                        Write-Host "========== DOCKER BUILD OUTPUT =========="
                        Get-Content $stdoutFile | ForEach-Object {
                            Write-Host $_
                        }
                    }

                    if (Test-Path $stderrFile) {
                        Write-Host "========== DOCKER BUILD PROGRESS =========="
                        Get-Content $stderrFile | ForEach-Object {
                            Write-Host $_
                        }
                    }

                    if ($process.ExitCode -ne 0) {
                        throw "Docker build failed. Exit code: $($process.ExitCode)"
                    }

                    & docker.exe image inspect $env:IMAGE_FULL *> $null

                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker image verification failed"
                    }

                    Write-Host "Docker image built and verified successfully"
                '''
            }
        }

        // ==================================================
        // 5. PUSH DOCKER HUB
        // ==================================================

        stage('Push Docker Hub') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: "${DOCKERHUB_CREDENTIALS}",
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_PASSWORD'
                    )
                ]) {
                    powershell '''
                        $ErrorActionPreference = "Stop"

                        $docker = (Get-Command docker.exe -ErrorAction Stop).Source

                        Write-Host "Starting Docker Hub authentication"

                        # Use .NET Process to provide the token through stdin.
                        # The token is not included in the Docker command line.

                        $psi = New-Object System.Diagnostics.ProcessStartInfo
                        $psi.FileName = $docker
                        $psi.Arguments = 'login -u "' + $env:DOCKER_USER + '" --password-stdin'
                        $psi.UseShellExecute = $false
                        $psi.CreateNoWindow = $true
                        $psi.RedirectStandardInput = $true
                        $psi.RedirectStandardOutput = $true
                        $psi.RedirectStandardError = $true

                        $loginProcess = New-Object System.Diagnostics.Process
                        $loginProcess.StartInfo = $psi

                        try {
                            [void]$loginProcess.Start()

                            $loginProcess.StandardInput.WriteLine($env:DOCKER_PASSWORD)
                            $loginProcess.StandardInput.Close()

                            $loginOutput = $loginProcess.StandardOutput.ReadToEnd()
                            $loginError = $loginProcess.StandardError.ReadToEnd()

                            $loginProcess.WaitForExit()

                            if ($loginOutput) {
                                Write-Host $loginOutput
                            }

                            if ($loginError) {
                                Write-Host $loginError
                            }

                            if ($loginProcess.ExitCode -ne 0) {
                                throw "Docker Hub authentication failed. Verify the Jenkins username and access token."
                            }

                            Write-Host "Docker Hub authentication successful"
                        }
                        finally {
                            $loginProcess.Dispose()
                        }

                        # ----------------------------------
                        # Push image using redirected files
                        # ----------------------------------

                        $stdoutFile = Join-Path $env:WORKSPACE "docker-push-output.log"
                        $stderrFile = Join-Path $env:WORKSPACE "docker-push-error.log"

                        Remove-Item $stdoutFile, $stderrFile `
                            -Force -ErrorAction SilentlyContinue

                        $argumentLine = 'push "' + $env:IMAGE_FULL + '"'

                        Write-Host "Pushing image: $env:IMAGE_FULL"

                        try {
                            $pushProcess = Start-Process `
                                -FilePath $docker `
                                -ArgumentList $argumentLine `
                                -WorkingDirectory $env:WORKSPACE `
                                -NoNewWindow `
                                -Wait `
                                -PassThru `
                                -RedirectStandardOutput $stdoutFile `
                                -RedirectStandardError $stderrFile

                            if (Test-Path $stdoutFile) {
                                Get-Content $stdoutFile | ForEach-Object {
                                    Write-Host $_
                                }
                            }

                            if (Test-Path $stderrFile) {
                                Get-Content $stderrFile | ForEach-Object {
                                    Write-Host $_
                                }
                            }

                            if ($pushProcess.ExitCode -ne 0) {
                                throw "Docker image push failed. Exit code: $($pushProcess.ExitCode)"
                            }

                            Write-Host "Docker image pushed successfully: $env:IMAGE_FULL"
                        }
                        finally {
                            & $docker logout | Out-Null

                            Remove-Item $stdoutFile, $stderrFile `
                                -Force -ErrorAction SilentlyContinue
                        }
                    '''
                }
            }
        }

        // ==================================================
        // 6. DATABASE BACKUP AND MODULE DEPLOYMENT
        // ==================================================

        stage('Backup and Module Deployment') {
            steps {
                withCredentials([
                    file(
                        credentialsId: "${KUBECONFIG_CREDENTIALS}",
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    powershell '''
                        $ErrorActionPreference = "Stop"

                        $env:KUBECONFIG = $env:KUBECONFIG_FILE

                        # ----------------------------------
                        # External command helper
                        # ----------------------------------

                        function Quote-Argument {
                            param([string]$Value)

                            return '"' + $Value.Replace('"', '\\"') + '"'
                        }

                        function Invoke-External {
                            param(
                                [string]$Executable,
                                [string[]]$Arguments
                            )

                            $stdoutFile = Join-Path $env:WORKSPACE "native-stdout.tmp"
                            $stderrFile = Join-Path $env:WORKSPACE "native-stderr.tmp"

                            Remove-Item $stdoutFile, $stderrFile `
                                -Force -ErrorAction SilentlyContinue

                            $quotedArguments = @(
                                $Arguments | ForEach-Object {
                                    Quote-Argument ([string]$_)
                                }
                            )

                            $argumentLine = $quotedArguments -join " "

                            $process = Start-Process `
                                -FilePath $Executable `
                                -ArgumentList $argumentLine `
                                -WorkingDirectory $env:WORKSPACE `
                                -NoNewWindow `
                                -Wait `
                                -PassThru `
                                -RedirectStandardOutput $stdoutFile `
                                -RedirectStandardError $stderrFile

                            $stdout = ""
                            $stderr = ""

                            if (Test-Path $stdoutFile) {
                                $stdout = Get-Content $stdoutFile -Raw
                            }

                            if (Test-Path $stderrFile) {
                                $stderr = Get-Content $stderrFile -Raw
                            }

                            if ($stdout) {
                                Write-Host $stdout
                            }

                            if ($stderr) {
                                Write-Host $stderr
                            }

                            return [PSCustomObject]@{
                                ExitCode = $process.ExitCode
                                StdOut   = $stdout
                                StdErr   = $stderr
                            }
                        }

                        function Invoke-Kubectl {
                            param([string[]]$Arguments)

                            $kubectl = (Get-Command kubectl.exe -ErrorAction Stop).Source

                            $result = Invoke-External `
                                -Executable $kubectl `
                                -Arguments $Arguments

                            if ($result.ExitCode -ne 0) {
                                throw "kubectl failed (exit $($result.ExitCode)): $($Arguments -join ' ')"
                            }

                            return $result.StdOut.Trim()
                        }

                        # ----------------------------------
                        # Kubernetes connectivity
                        # ----------------------------------

                        Write-Host "Checking Kubernetes connection"

                        Invoke-Kubectl @("cluster-info") | Out-Null
                        Invoke-Kubectl @("get", "nodes") | Out-Null

                        Invoke-Kubectl @(
                            "get", "namespace", $env:K8S_NAMESPACE
                        ) | Out-Null

                        # ----------------------------------
                        # Check deployments
                        # ----------------------------------

                        Write-Host "Checking PostgreSQL deployment"

                        Invoke-Kubectl @(
                            "get", "deployment", $env:POSTGRES_DEPLOYMENT,
                            "-n", $env:K8S_NAMESPACE
                        ) | Out-Null

                        Write-Host "Checking Odoo deployment"

                        $odooJson = Invoke-Kubectl @(
                            "get", "deployment", $env:ODOO_DEPLOYMENT,
                            "-n", $env:K8S_NAMESPACE, "-o", "json"
                        )

                        $odooDeployment = $odooJson | ConvertFrom-Json

                        $originalReplicas = [int]$odooDeployment.spec.replicas

                        if ($originalReplicas -lt 1) {
                            $originalReplicas = 1
                        }

                        Write-Host "Original Odoo replicas: $originalReplicas"

                        $odooSelector = $odooDeployment.spec.selector.matchLabels

                        if (-not $odooSelector) {
                            throw "Odoo deployment selector not found"
                        }

                        $odooSelectorParts = @()

                        foreach ($key in $odooSelector.PSObject.Properties.Name) {
                            $odooSelectorParts += "$key=$($odooSelector.$key)"
                        }

                        $odooLabelSelector = $odooSelectorParts -join ","

                        # ----------------------------------
                        # Find PostgreSQL pod
                        # ----------------------------------

                        $pgJson = Invoke-Kubectl @(
                            "get", "deployment", $env:POSTGRES_DEPLOYMENT,
                            "-n", $env:K8S_NAMESPACE, "-o", "json"
                        )

                        $pgDeployment = $pgJson | ConvertFrom-Json
                        $pgSelector = $pgDeployment.spec.selector.matchLabels

                        if (-not $pgSelector) {
                            throw "PostgreSQL deployment selector not found"
                        }

                        $pgSelectorParts = @()

                        foreach ($key in $pgSelector.PSObject.Properties.Name) {
                            $pgSelectorParts += "$key=$($pgSelector.$key)"
                        }

                        $pgLabelSelector = $pgSelectorParts -join ","

                        $podsJson = Invoke-Kubectl @(
                            "get", "pods", "-n", $env:K8S_NAMESPACE,
                            "-l", $pgLabelSelector, "-o", "json"
                        )

                        $pods = ($podsJson | ConvertFrom-Json).items

                        $pgPod = $pods | Where-Object {
                            $_.status.phase -eq "Running"
                        } | Select-Object -First 1

                        if (-not $pgPod) {
                            throw "No running PostgreSQL pod found"
                        }

                        $pgPodName = $pgPod.metadata.name

                        Write-Host "PostgreSQL pod: $pgPodName"

                        # ----------------------------------
                        # Read PostgreSQL username
                        # ----------------------------------

                        $secretJson = Invoke-Kubectl @(
                            "get", "secret", $env:DB_SECRET,
                            "-n", $env:K8S_NAMESPACE, "-o", "json"
                        )

                        $secret = $secretJson | ConvertFrom-Json
                        $encodedUser = $secret.data.POSTGRES_USER

                        if (-not $encodedUser) {
                            throw "POSTGRES_USER missing from Secret $env:DB_SECRET"
                        }

                        $dbUser = [Text.Encoding]::UTF8.GetString(
                            [Convert]::FromBase64String($encodedUser)
                        )

                        # ----------------------------------
                        # PostgreSQL backup
                        # ----------------------------------

                        New-Item -ItemType Directory `
                            -Force -Path $env:BACKUP_DIR | Out-Null

                        $backupName = "odoo18-$($env:BUILD_NUMBER)-$(Get-Date -Format yyyyMMdd-HHmmss).dump"

                        $remoteBackup = "/tmp/$backupName"

                        $localBackup = Join-Path `
                            $env:WORKSPACE `
                            "$($env:BACKUP_DIR)/$backupName"

                        $dumpCommand = "pg_dump -U '$dbUser' -d '$env:DATABASE_NAME' -Fc -f '$remoteBackup'"

                        Write-Host "Creating PostgreSQL custom-format backup"

                        Invoke-Kubectl @(
                            "exec", "-n", $env:K8S_NAMESPACE,
                            $pgPodName, "--", "sh", "-c", $dumpCommand
                        ) | Out-Null

                        Write-Host "Copying backup to Jenkins workspace"

                        Invoke-Kubectl @(
                            "cp",
                            "$($env:K8S_NAMESPACE)/$($pgPodName):$remoteBackup",
                            $localBackup
                        ) | Out-Null

                        if (!(Test-Path $localBackup)) {
                            throw "PostgreSQL backup was not copied"
                        }

                        $backupInfo = Get-Item $localBackup

                        if ($backupInfo.Length -lt 100) {
                            throw "PostgreSQL backup is unexpectedly small"
                        }

                        # Verify PostgreSQL custom-format signature.
                        $stream = [System.IO.File]::OpenRead($localBackup)

                        try {
                            $header = New-Object byte[] 5
                            [void]$stream.Read($header, 0, 5)
                        }
                        finally {
                            $stream.Dispose()
                        }

                        $headerText = [System.Text.Encoding]::ASCII.GetString($header)

                        if ($headerText -ne "PGDMP") {
                            throw "Invalid PostgreSQL custom-format backup"
                        }

                        Write-Host "PostgreSQL backup verified"
                        Write-Host "Backup path: $localBackup"
                        Write-Host "Backup size: $($backupInfo.Length) bytes"

                        # ----------------------------------
                        # Scale Odoo down
                        # ----------------------------------

                        $deploymentScaledDown = $false

                        try {
                            Write-Host "Scaling Odoo deployment to zero"

                            Invoke-Kubectl @(
                                "scale", "deployment", $env:ODOO_DEPLOYMENT,
                                "-n", $env:K8S_NAMESPACE, "--replicas=0"
                            ) | Out-Null

                            $deploymentScaledDown = $true

                            Invoke-Kubectl @(
                                "wait", "--for=delete", "pod",
                                "-l", $odooLabelSelector,
                                "-n", $env:K8S_NAMESPACE,
                                "--timeout=300s"
                            ) | Out-Null

                            # ----------------------------------
                            # Prepare Kubernetes Job manifest
                            # ----------------------------------

                            if (!(Test-Path $env:K8S_JOB_TEMPLATE)) {
                                throw "Job manifest not found: $env:K8S_JOB_TEMPLATE"
                            }

                            $manifest = Get-Content $env:K8S_JOB_TEMPLATE -Raw

                            $requiredPlaceholders = @(
                                "IMAGE_PLACEHOLDER",
                                "__MODULE_ACTION__",
                                "__MODULES__"
                            )

                            foreach ($placeholder in $requiredPlaceholders) {
                                if (!$manifest.Contains($placeholder)) {
                                    throw "Missing Job manifest placeholder: $placeholder"
                                }
                            }

                            $manifest = $manifest.Replace(
                                "IMAGE_PLACEHOLDER", $env:IMAGE_FULL
                            )

                            $manifest = $manifest.Replace(
                                "__MODULE_ACTION__", $env:ODOO_ACTION
                            )

                            $manifest = $manifest.Replace(
                                "__MODULES__", $env:MODULE_LIST
                            )

                            $generatedManifest = Join-Path `
                                $env:WORKSPACE "odoo-module-job-generated.yaml"

                            [System.IO.File]::WriteAllText(
                                $generatedManifest,
                                $manifest,
                                (New-Object System.Text.UTF8Encoding($false))
                            )

                            # ----------------------------------
                            # Delete previous Job
                            # ----------------------------------

                            Write-Host "Deleting previous module Job"

                            Invoke-Kubectl @(
                                "delete", "job", $env:K8S_JOB_NAME,
                                "-n", $env:K8S_NAMESPACE,
                                "--ignore-not-found=true"
                            ) | Out-Null

                            # ----------------------------------
                            # Apply new Job
                            # ----------------------------------

                            Write-Host "Applying Odoo module Job"

                            Invoke-Kubectl @(
                                "apply", "-f", $generatedManifest,
                                "-n", $env:K8S_NAMESPACE
                            ) | Out-Null

                            # ----------------------------------
                            # Wait for module installation
                            # ----------------------------------

                            Write-Host "Waiting for Odoo module installation"

                            Invoke-Kubectl @(
                                "wait", "--for=condition=complete",
                                "job/$($env:K8S_JOB_NAME)",
                                "-n", $env:K8S_NAMESPACE,
                                "--timeout=1800s"
                            ) | Out-Null

                            Write-Host "Module installation Job completed"

                            # ----------------------------------
                            # Display Job logs
                            # ----------------------------------

                            Write-Host "Odoo module installation logs"

                            Invoke-Kubectl @(
                                "logs", "job/$($env:K8S_JOB_NAME)",
                                "-n", $env:K8S_NAMESPACE
                            ) | Out-Null

                            # ----------------------------------
                            # Update Odoo image
                            # ----------------------------------

                            Write-Host "Updating Odoo deployment image"

                            Invoke-Kubectl @(
                                "set", "image",
                                "deployment/$($env:ODOO_DEPLOYMENT)",
                                "odoo=$($env:IMAGE_FULL)",
                                "-n", $env:K8S_NAMESPACE
                            ) | Out-Null
                        }
                        finally {
                            if ($deploymentScaledDown) {
                                Write-Host "Restoring Odoo replicas: $originalReplicas"

                                Invoke-Kubectl @(
                                    "scale", "deployment", $env:ODOO_DEPLOYMENT,
                                    "-n", $env:K8S_NAMESPACE,
                                    "--replicas=$originalReplicas"
                                ) | Out-Null
                            }

                            Write-Host "Removing temporary PostgreSQL backup"

                            try {
                                Invoke-Kubectl @(
                                    "exec", "-n", $env:K8S_NAMESPACE,
                                    $pgPodName, "--", "rm", "-f", $remoteBackup
                                ) | Out-Null
                            }
                            catch {
                                Write-Warning "Could not remove temporary backup: $_"
                            }
                        }

                        Write-Host "Backup and module deployment completed"
                    '''
                }
            }
        }

        // ==================================================
        // 7. VERIFY DEPLOYMENT
        // ==================================================

        stage('Verify Deployment') {
            steps {
                withCredentials([
                    file(
                        credentialsId: "${KUBECONFIG_CREDENTIALS}",
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    powershell '''
                        $ErrorActionPreference = "Stop"

                        $env:KUBECONFIG = $env:KUBECONFIG_FILE

                        Write-Host "Checking Odoo rollout"

                        kubectl rollout status deployment/odoo `
                            -n $env:K8S_NAMESPACE `
                            --timeout=600s

                        if ($LASTEXITCODE -ne 0) {
                            throw "Odoo rollout failed"
                        }

                        Write-Host "Checking Odoo deployment"

                        kubectl get deployment odoo -n $env:K8S_NAMESPACE

                        if ($LASTEXITCODE -ne 0) {
                            throw "Odoo deployment verification failed"
                        }

                        Write-Host "Checking Kubernetes pods"

                        kubectl get pods -n $env:K8S_NAMESPACE

                        if ($LASTEXITCODE -ne 0) {
                            throw "Pod verification failed"
                        }

                        Write-Host "Checking module installation Job"

                        kubectl get job odoo-module-install `
                            -n $env:K8S_NAMESPACE

                        if ($LASTEXITCODE -ne 0) {
                            throw "Module Job verification failed"
                        }

                        Write-Host "Odoo deployment verification successful"
                    '''
                }
            }
        }
    }

    // ======================================================
    // POST ACTIONS
    // ======================================================

    post {
        always {
            echo 'Archiving PostgreSQL database backup'

            archiveArtifacts(
                artifacts: 'db-backup/*.dump',
                allowEmptyArchive: true,
                fingerprint: true
            )

            echo 'Jenkins pipeline execution completed'
        }

        success {
            echo '''
            =========================================
                ODOO 18 DEPLOYMENT SUCCESSFUL
            =========================================
            GitHub checkout completed.
            Docker image built and pushed.
            PostgreSQL backup created.
            Odoo module Job completed.
            Odoo deployment verified.
            =========================================
            '''
        }

        failure {
            echo '''
            =========================================
                  ODOO 18 DEPLOYMENT FAILED
            =========================================
            Review the failed Jenkins stage.
            Check Docker build and push logs.
            Check Kubernetes Job and pod logs.
            Verify the PostgreSQL backup.
            =========================================
            '''
        }
    }
}
