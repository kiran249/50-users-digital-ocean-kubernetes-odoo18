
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
            description: 'INSTALL new modules or UPGRADE existing modules'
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

        stage('Validate Modules') {
            steps {
                script {
                    def modules = params.MODULES.trim()

                    if (!modules) {
                        error('MODULES parameter cannot be empty')
                    }

                    if (!(modules ==~ /[a-zA-Z0-9_]+(,[a-zA-Z0-9_]+)*/)) {
                        error('Invalid module names. Use comma-separated technical names without spaces.')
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

        stage('Check Environment') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    foreach ($tool in @("docker", "kubectl", "git")) {
                        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
                            throw "$tool is not installed or not available in Jenkins PATH"
                        }
                        Write-Host "$tool is available"
                    }

                    docker --version
                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker is not working"
                    }

                    kubectl version --client
                    if ($LASTEXITCODE -ne 0) {
                        throw "kubectl is not working"
                    }

                    git --version
                    if ($LASTEXITCODE -ne 0) {
                        throw "Git is not working"
                    }

                    Write-Host "Windows environment verification successful"
                '''
            }
        }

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
                        $found = @(Get-ChildItem -Path $root -Filter Dockerfile -File -Recurse |
                            Where-Object { $_.FullName -notmatch '\\\\.git\\\\|@tmp' })

                        if ($found.Count -eq 1) {
                            $dockerfile = $found[0].FullName
                        } else {
                            throw "Dockerfile not found or multiple Dockerfiles found. Place it in root or docker/Dockerfile."
                        }
                    }

                    Write-Host "Dockerfile: $dockerfile"
                    Write-Host "Build context: $root"
                    Write-Host "Image: $env:IMAGE_FULL"

                    # Merge Docker stderr into stdout to avoid PowerShell
                    # treating BuildKit progress messages as terminating errors.
                    & docker build --progress=plain `
                        -t $env:IMAGE_FULL `
                        -f $dockerfile `
                        $root 2>&1 |
                        ForEach-Object { Write-Host "$_" }

                    $buildExitCode = $LASTEXITCODE

                    if ($buildExitCode -ne 0) {
                        throw "Docker build failed with exit code $buildExitCode"
                    }

                    & docker image inspect $env:IMAGE_FULL *> $null

                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker image verification failed"
                    }

                    Write-Host "Docker image built and verified successfully"
                '''
            }
        }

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

                        $env:DOCKER_PASSWORD |
                            docker login -u $env:DOCKER_USER --password-stdin

                        if ($LASTEXITCODE -ne 0) {
                            throw "Docker Hub login failed"
                        }

                        & docker push $env:IMAGE_FULL 2>&1 |
                            ForEach-Object { Write-Host "$_" }

                        $pushExitCode = $LASTEXITCODE

                        if ($pushExitCode -ne 0) {
                            throw "Docker image push failed with exit code $pushExitCode"
                        }

                        Write-Host "Docker image pushed successfully: $env:IMAGE_FULL"

                        docker logout
                    '''
                }
            }
        }

        stage('Backup and Module Deployment') {
            steps {
                withCredentials([
                    file(
                        credentialsId: "${KUBECONFIG_CREDENTIALS}",
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    script {
                        powershell '''
                            $ErrorActionPreference = "Stop"

                            $env:KUBECONFIG = $env:KUBECONFIG_FILE

                            function Invoke-Kubectl {
                                param([string[]]$Arguments)

                                $output = & kubectl @Arguments 2>&1
                                $rc = $LASTEXITCODE

                                $output | ForEach-Object { Write-Host "$_" }

                                if ($rc -ne 0) {
                                    throw "kubectl command failed (exit $rc): kubectl $($Arguments -join ' ')"
                                }

                                return ($output -join "`n")
                            }

                            Write-Host "Checking Kubernetes connection"

                            Invoke-Kubectl @("cluster-info") | Out-Null
                            Invoke-Kubectl @("get", "nodes") | Out-Null

                            Write-Host "Checking namespace"

                            Invoke-Kubectl @(
                                "get", "namespace", $env:K8S_NAMESPACE
                            ) | Out-Null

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

                            # Find a running PostgreSQL pod using the deployment selector.
                            $pgJson = Invoke-Kubectl @(
                                "get", "deployment", $env:POSTGRES_DEPLOYMENT,
                                "-n", $env:K8S_NAMESPACE, "-o", "json"
                            )

                            $pgDeployment = $pgJson | ConvertFrom-Json
                            $pgSelector = $pgDeployment.spec.selector.matchLabels

                            if (-not $pgSelector) {
                                throw "PostgreSQL deployment has no matchLabels selector"
                            }

                            $selectorParts = @()
                            foreach ($key in $pgSelector.PSObject.Properties.Name) {
                                $selectorParts += "$key=$($pgSelector.$key)"
                            }
                            $pgLabelSelector = $selectorParts -join ","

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

                            # Read the database username from the Kubernetes Secret.
                            $secretJson = Invoke-Kubectl @(
                                "get", "secret", $env:DB_SECRET,
                                "-n", $env:K8S_NAMESPACE, "-o", "json"
                            )

                            $secret = $secretJson | ConvertFrom-Json
                            $encodedUser = $secret.data.POSTGRES_USER

                            if (-not $encodedUser) {
                                throw "POSTGRES_USER key not found in Secret $env:DB_SECRET"
                            }

                            $dbUser = [Text.Encoding]::UTF8.GetString(
                                [Convert]::FromBase64String($encodedUser)
                            )

                            # Create a compressed PostgreSQL backup inside the pod,
                            # then copy it to the Jenkins workspace.
                            New-Item -ItemType Directory -Force -Path $env:BACKUP_DIR | Out-Null

                            $backupName = "odoo18-$($env:BUILD_NUMBER)-$(Get-Date -Format yyyyMMdd-HHmmss).sql.gz"
                            $remoteBackup = "/tmp/$backupName"
                            $localBackup = Join-Path $env:WORKSPACE "$($env:BACKUP_DIR)/$backupName"

                            $dumpCommand = "pg_dump -U '$dbUser' -d '$env:DATABASE_NAME' -Fc -f '$remoteBackup'"

                            Write-Host "Creating PostgreSQL backup: $backupName"

                            Invoke-Kubectl @(
                                "exec", "-n", $env:K8S_NAMESPACE, $pgPodName,
                                "--", "sh", "-c", $dumpCommand
                            ) | Out-Null

                            Invoke-Kubectl @(
                                "cp", "$($env:K8S_NAMESPACE)/$($pgPodName):$remoteBackup",
                                $localBackup
                            ) | Out-Null

                            if (!(Test-Path $localBackup)) {
                                throw "Database backup was not copied to Jenkins workspace"
                            }

                            $backupInfo = Get-Item $localBackup

                            if ($backupInfo.Length -lt 100) {
                                throw "Database backup file is unexpectedly small"
                            }

                            Write-Host "Database backup copied: $localBackup"
                            Write-Host "Backup size: $($backupInfo.Length) bytes"

                            # Verify the PostgreSQL custom-format backup header.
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
                                throw "Backup is not a valid PostgreSQL custom-format dump"
                            }

                            Write-Host "PostgreSQL backup header verified"

                            # Find the Odoo deployment selector for restoring replicas.
                            $odooSelector = $odooDeployment.spec.selector.matchLabels
                            $odooSelectorParts = @()

                            foreach ($key in $odooSelector.PSObject.Properties.Name) {
                                $odooSelectorParts += "$key=$($odooSelector.$key)"
                            }

                            $odooLabelSelector = $odooSelectorParts -join ","

                            $deploymentScaledDown = $false

                            try {
                                Write-Host "Scaling Odoo down before module operation"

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

                                Write-Host "Deleting previous module Job if present"

                                & kubectl delete job $env:K8S_JOB_NAME `
                                    -n $env:K8S_NAMESPACE `
                                    --ignore-not-found=true

                                if ($LASTEXITCODE -ne 0) {
                                    throw "Could not delete previous module Job"
                                }

                                if (!(Test-Path $env:K8S_JOB_TEMPLATE)) {
                                    throw "Kubernetes Job template not found: $env:K8S_JOB_TEMPLATE"
                                }

                                $manifest = Get-Content $env:K8S_JOB_TEMPLATE -Raw

                                $manifest = $manifest.Replace(
                                    "IMAGE_PLACEHOLDER", $env:IMAGE_FULL
                                )

                                $manifest = $manifest.Replace(
                                    "__MODULE_ACTION__", $env:ODOO_ACTION
                                )

                                $manifest = $manifest.Replace(
                                    "__MODULES__", $env:MODULE_LIST
                                )

                                $generatedManifest = Join-Path $env:WORKSPACE "odoo-module-job-generated.yaml"

                                [System.IO.File]::WriteAllText(
                                    $generatedManifest,
                                    $manifest,
                                    (New-Object System.Text.UTF8Encoding($false))
                                )

                                Write-Host "Applying Odoo module Job"

                                Invoke-Kubectl @(
                                    "apply", "-f", $generatedManifest,
                                    "-n", $env:K8S_NAMESPACE
                                ) | Out-Null

                                Write-Host "Waiting for module Job completion"

                                Invoke-Kubectl @(
                                    "wait", "--for=condition=complete",
                                    "job/$($env:K8S_JOB_NAME)",
                                    "-n", $env:K8S_NAMESPACE,
                                    "--timeout=1800s"
                                ) | Out-Null

                                Write-Host "Module Job completed"

                                Invoke-Kubectl @(
                                    "logs", "job/$($env:K8S_JOB_NAME)",
                                    "-n", $env:K8S_NAMESPACE
                                ) | Out-Null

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

                                Write-Host "Removing temporary database backup from PostgreSQL pod"

                                & kubectl exec -n $env:K8S_NAMESPACE $pgPodName -- rm -f $remoteBackup

                                if ($LASTEXITCODE -ne 0) {
                                    Write-Warning "Could not remove temporary remote backup"
                                }
                            }

                            Write-Host "Backup and module deployment stage completed"
                        '''
                    }
                }
            }
        }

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

                        Write-Host "Verifying Odoo deployment"

                        kubectl rollout status deployment/odoo `
                            -n $env:K8S_NAMESPACE --timeout=600s

                        if ($LASTEXITCODE -ne 0) {
                            throw "Odoo deployment rollout failed"
                        }

                        kubectl get deployment odoo -n $env:K8S_NAMESPACE
                        if ($LASTEXITCODE -ne 0) {
                            throw "Could not retrieve Odoo deployment"
                        }

                        kubectl get pods -n $env:K8S_NAMESPACE
                        if ($LASTEXITCODE -ne 0) {
                            throw "Could not retrieve Kubernetes pods"
                        }

                        kubectl get job odoo-module-install -n $env:K8S_NAMESPACE
                        if ($LASTEXITCODE -ne 0) {
                            throw "Could not retrieve module installation Job"
                        }

                        Write-Host "Odoo deployment verification completed"
                    '''
                }
            }
        }
    }

    post {
        always {
            echo 'Archiving PostgreSQL database backup'

            archiveArtifacts(
                artifacts: 'db-backup/*.sql.gz',
                allowEmptyArchive: true,
                fingerprint: true
            )
        }

        success {
            echo '''
            ==================================
                 ODOO 18 DEPLOYMENT SUCCESS
            ==================================
            Docker image pushed successfully.
            Module deployment Job completed.
            Odoo deployment verification completed.
            ==================================
            '''
        }

        failure {
            echo '''
            ==================================
                  ODOO 18 DEPLOYMENT FAILED
            ==================================
            Check Jenkins Console Output.
            Check Docker build and push logs.
            Check Kubernetes Job and pod logs.
            Verify the archived PostgreSQL backup.
            ==================================
            '''
        }

        cleanup {
            echo 'Jenkins pipeline execution completed'
        }
    }
}
