
pipeline {

    agent any

    options {
        timestamps()
        disableConcurrentBuilds()
        skipDefaultCheckout(true)
    }

    parameters {
        string(
            name: 'MODULES',
            defaultValue: 'tbip_sales',
            description: 'Comma-separated module names without spaces'
        )

        choice(
            name: 'ACTION',
            choices: ['INSTALL', 'UPGRADE'],
            description: 'Select module operation'
        )
    }

    environment {
        NAMESPACE = 'odoo18'

        DOCKER_IMAGE = 'rkiranreddy0296/odoo18-custom-addons'

        DATABASE_NAME = 'test-db'

        DOCKER_CREDENTIALS = 'dockerhub-credentials'

        KUBECONFIG_CREDENTIALS = 'kubeconfig-odoo'
    }

    stages {

        // ==========================================
        // 1. CHECKOUT GITHUB
        // ==========================================

        stage('Checkout GitHub') {
            steps {
                checkout scm
                echo 'GitHub checkout completed'
            }
        }

        // ==========================================
        // 2. VALIDATE MODULES
        // ==========================================

        stage('Validate Modules') {
            steps {
                script {

                    env.MODULES_CSV = params.MODULES.trim()

                    if (!(env.MODULES_CSV ==~ /[a-zA-Z0-9_]+(,[a-zA-Z0-9_]+)*/)) {
                        error('Invalid module names. Use comma-separated names without spaces.')
                    }

                    env.MODULE_ACTION =
                        params.ACTION == 'INSTALL' ? '-i' : '-u'

                    env.IMAGE =
                        "${DOCKER_IMAGE}:build-${BUILD_NUMBER}"

                    echo "Modules: ${env.MODULES_CSV}"
                    echo "Action: ${params.ACTION}"
                    echo "Odoo action: ${env.MODULE_ACTION}"
                    echo "Docker image: ${env.IMAGE}"
                }
            }
        }

        // ==========================================
        // 3. CHECK WINDOWS ENVIRONMENT
        // ==========================================

        stage('Check Environment') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    Write-Host "Checking required tools"

                    $tools = @("docker", "kubectl", "git")

                    foreach ($tool in $tools) {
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

                    Write-Host "Environment verification successful"
                '''
            }
        }

        // ==========================================
        // 4. BUILD DOCKER IMAGE
        // ==========================================

        stage('Build Docker Image') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    Write-Host "Building Odoo custom addons image"

                    docker build --pull `
                        -t "$env:IMAGE" `
                        -f Dockerfile .

                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker image build failed"
                    }

                    Write-Host "Docker image build successful"
                '''
            }
        }

        // ==========================================
        // 5. PUSH DOCKER HUB
        // ==========================================

        stage('Push Docker Hub') {
            steps {

                withCredentials([
                    usernamePassword(
                        credentialsId: 'dockerhub-credentials',
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_PASS'
                    )
                ]) {

                    powershell '''
                        $ErrorActionPreference = "Stop"

                        try {

                            Write-Host "Logging into Docker Hub"

                            $env:DOCKER_PASS |
                                docker login `
                                    -u $env:DOCKER_USER `
                                    --password-stdin

                            if ($LASTEXITCODE -ne 0) {
                                throw "Docker Hub login failed"
                            }

                            Write-Host "Pushing image: $env:IMAGE"

                            docker push $env:IMAGE

                            if ($LASTEXITCODE -ne 0) {
                                throw "Docker image push failed"
                            }

                            Write-Host "Docker image pushed successfully"

                        }
                        finally {
                            docker logout
                        }
                    '''
                }
            }
        }

        // ==========================================
        // 6. BACKUP AND MODULE DEPLOYMENT
        // ==========================================

        stage('Backup and Module Deployment') {
            steps {

                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG'
                    )
                ]) {

                    powershell '''
                        $ErrorActionPreference = "Stop"

                        $env:KUBECONFIG = $env:KUBECONFIG

                        $backupDirectory = Join-Path $env:WORKSPACE "db-backup"

                        New-Item -ItemType Directory `
                            -Path $backupDirectory `
                            -Force | Out-Null

                        $backupFile = Join-Path $backupDirectory `
                            "$($env:DATABASE_NAME)-$($env:BUILD_NUMBER).sql.gz"

                        $remoteBackup = "/tmp/$($env:DATABASE_NAME)-$($env:BUILD_NUMBER).sql.gz"

                        $originalReplicas = 1
                        $deploymentScaledDown = $false

                        function Invoke-Kubectl {
                            param(
                                [string[]]$KubectlArgs
                            )

                            & kubectl @KubectlArgs

                            if ($LASTEXITCODE -ne 0) {
                                throw "kubectl command failed: $($KubectlArgs -join ' ')"
                            }
                        }

                        try {

                            Write-Host "=================================="
                            Write-Host "KUBERNETES DEPLOYMENT"
                            Write-Host "=================================="

                            Invoke-Kubectl @(
                                "cluster-info"
                            )

                            # CHECK DEPLOYMENTS

                            Invoke-Kubectl @(
                                "get", "deployment", "odoo",
                                "-n", $env:NAMESPACE
                            )

                            Invoke-Kubectl @(
                                "get", "deployment", "postgres",
                                "-n", $env:NAMESPACE
                            )

                            # GET POSTGRES POD

                            Write-Host "Finding PostgreSQL pod"

                            $postgresDeployment = kubectl get deployment postgres `
                                -n $env:NAMESPACE -o json | ConvertFrom-Json

                            if ($LASTEXITCODE -ne 0) {
                                throw "Unable to read PostgreSQL deployment"
                            }

                            $selector = $postgresDeployment.spec.selector.matchLabels

                            $selectorString = (
                                $selector.PSObject.Properties |
                                ForEach-Object {
                                    "$($_.Name)=$($_.Value)"
                                }
                            ) -join ","

                            $postgresPods = kubectl get pods `
                                -n $env:NAMESPACE `
                                -l $selectorString `
                                -o json | ConvertFrom-Json

                            if ($LASTEXITCODE -ne 0) {
                                throw "Unable to find PostgreSQL pods"
                            }

                            $postgresPod = $postgresPods.items |
                                Where-Object {
                                    $_.status.phase -eq "Running"
                                } |
                                Select-Object -First 1

                            if (-not $postgresPod) {
                                throw "No running PostgreSQL pod found"
                            }

                            $postgresPodName = $postgresPod.metadata.name

                            Write-Host "PostgreSQL Pod: $postgresPodName"

                            # DATABASE BACKUP

                            Write-Host "Creating PostgreSQL backup"

                            Invoke-Kubectl @(
                                "exec",
                                $postgresPodName,
                                "-n", $env:NAMESPACE,
                                "--",
                                "sh", "-c",
                                "pg_dump -U `"`$POSTGRES_USER`" -d `"$($env:DATABASE_NAME)`" | gzip > `"$remoteBackup`""
                            )

                            # COPY BACKUP FROM POD

                            Invoke-Kubectl @(
                                "cp",
                                "$($env:NAMESPACE)/${postgresPodName}:$remoteBackup",
                                $backupFile
                            )

                            if (-not (Test-Path $backupFile)) {
                                throw "PostgreSQL backup file was not created"
                            }

                            if ((Get-Item $backupFile).Length -eq 0) {
                                throw "PostgreSQL backup file is empty"
                            }

                            Write-Host "Database backup completed"

                            # GET ORIGINAL REPLICA COUNT

                            $deployment = kubectl get deployment odoo `
                                -n $env:NAMESPACE -o json | ConvertFrom-Json

                            if ($LASTEXITCODE -ne 0) {
                                throw "Unable to read Odoo deployment"
                            }

                            $originalReplicas = [int]$deployment.spec.replicas

                            Write-Host "Original Odoo replicas: $originalReplicas"

                            # STOP ODOO

                            Write-Host "Stopping Odoo application"

                            Invoke-Kubectl @(
                                "scale", "deployment/odoo",
                                "-n", $env:NAMESPACE,
                                "--replicas=0"
                            )

                            $deploymentScaledDown = $true

                            # WAIT FOR ODOO PODS TO TERMINATE

                            $odooSelector = $deployment.spec.selector.matchLabels

                            $odooSelectorString = (
                                $odooSelector.PSObject.Properties |
                                ForEach-Object {
                                    "$($_.Name)=$($_.Value)"
                                }
                            ) -join ","

                            $deadline = (Get-Date).AddMinutes(5)

                            do {
                                $remainingPods = kubectl get pods `
                                    -n $env:NAMESPACE `
                                    -l $odooSelectorString `
                                    -o json | ConvertFrom-Json

                                if ($LASTEXITCODE -ne 0) {
                                    throw "Unable to check Odoo pods"
                                }

                                $activePods = @(
                                    $remainingPods.items |
                                    Where-Object {
                                        $_.status.phase -ne "Succeeded" -and
                                        $_.status.phase -ne "Failed"
                                    }
                                )

                                if ($activePods.Count -eq 0) {
                                    break
                                }

                                Start-Sleep -Seconds 5

                            } while ((Get-Date) -lt $deadline)

                            if ($activePods.Count -gt 0) {
                                throw "Odoo pods did not terminate within 5 minutes"
                            }

                            Write-Host "Odoo stopped successfully"

                            # DELETE OLD JOB

                            Invoke-Kubectl @(
                                "delete", "job", "odoo-module-deploy",
                                "-n", $env:NAMESPACE,
                                "--ignore-not-found=true",
                                "--wait=true"
                            )

                            # PREPARE JOB YAML

                            $jobTemplate = Join-Path $env:WORKSPACE `
                                "k8s/odoo-module-job.yaml"

                            if (-not (Test-Path $jobTemplate)) {
                                throw "k8s/odoo-module-job.yaml not found"
                            }

                            $jobYaml = Get-Content $jobTemplate -Raw

                            $jobYaml = $jobYaml.Replace(
                                "IMAGE_PLACEHOLDER",
                                $env:IMAGE
                            )

                            $jobYaml = $jobYaml.Replace(
                                "__MODULE_ACTION__",
                                $env:MODULE_ACTION
                            )

                            $jobYaml = $jobYaml.Replace(
                                "__MODULES__",
                                $env:MODULES_CSV
                            )

                            $tempJobFile = Join-Path $env:WORKSPACE `
                                "odoo-module-job-generated.yaml"

                            Set-Content -Path $tempJobFile `
                                -Value $jobYaml -Encoding UTF8

                            # APPLY JOB

                            Write-Host "Applying Odoo module Job"

                            Invoke-Kubectl @(
                                "apply", "-f", $tempJobFile
                            )

                            # WAIT FOR JOB

                            Write-Host "Waiting for module operation"

                            Invoke-Kubectl @(
                                "wait",
                                "--for=condition=complete",
                                "job/odoo-module-deploy",
                                "-n", $env:NAMESPACE,
                                "--timeout=1800s"
                            )

                            # DISPLAY JOB LOGS

                            Invoke-Kubectl @(
                                "logs",
                                "job/odoo-module-deploy",
                                "-n", $env:NAMESPACE
                            )

                            # UPDATE ODOO IMAGE

                            Write-Host "Updating Odoo Deployment image"

                            Invoke-Kubectl @(
                                "set", "image",
                                "deployment/odoo",
                                "odoo=$($env:IMAGE)",
                                "-n", $env:NAMESPACE
                            )

                            # RESTORE REPLICAS

                            Write-Host "Restoring Odoo replicas"

                            Invoke-Kubectl @(
                                "scale", "deployment/odoo",
                                "-n", $env:NAMESPACE,
                                "--replicas=$originalReplicas"
                            )

                            Invoke-Kubectl @(
                                "rollout", "status",
                                "deployment/odoo",
                                "-n", $env:NAMESPACE,
                                "--timeout=600s"
                            )

                            $deploymentScaledDown = $false

                            Write-Host "Odoo deployment completed successfully"

                        }
                        finally {

                            # ALWAYS RESTORE ODOO REPLICAS
                            # IF DEPLOYMENT FAILED AFTER SCALING DOWN.

                            if ($deploymentScaledDown) {

                                Write-Host "Restoring original Odoo replica count after failure"

                                kubectl scale deployment/odoo `
                                    -n $env:NAMESPACE `
                                    --replicas=$originalReplicas

                                if ($LASTEXITCODE -eq 0) {

                                    kubectl rollout status deployment/odoo `
                                        -n $env:NAMESPACE `
                                        --timeout=600s

                                    if ($LASTEXITCODE -ne 0) {
                                        Write-Warning "Odoo rollout did not complete successfully"
                                    }

                                } else {
                                    Write-Warning "Could not restore Odoo replicas automatically"
                                }
                            }

                            # CLEAN REMOTE BACKUP FILE

                            if ($postgresPodName) {

                                kubectl exec $postgresPodName `
                                    -n $env:NAMESPACE `
                                    -- rm -f $remoteBackup

                            }
                        }
                    '''
                }
            }
        }

        // ==========================================
        // 7. VERIFY DEPLOYMENT
        // ==========================================

        stage('Verify Deployment') {
            steps {

                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG'
                    )
                ]) {

                    powershell '''
                        $ErrorActionPreference = "Stop"

                        Write-Host "=================================="
                        Write-Host "VERIFYING ODOO DEPLOYMENT"
                        Write-Host "=================================="

                        $env:KUBECONFIG = $env:KUBECONFIG

                        Write-Host "Odoo Pods"

                        kubectl get pods -n $env:NAMESPACE -o wide

                        if ($LASTEXITCODE -ne 0) {
                            throw "Unable to retrieve Odoo pods"
                        }

                        Write-Host "Odoo Deployment"

                        kubectl get deployment odoo -n $env:NAMESPACE

                        if ($LASTEXITCODE -ne 0) {
                            throw "Unable to retrieve Odoo deployment"
                        }

                        Write-Host "Deployed Docker Image"

                        kubectl get deployment odoo `
                            -n $env:NAMESPACE `
                            -o "jsonpath={.spec.template.spec.containers[?(@.name==`"odoo`")].image}"

                        if ($LASTEXITCODE -ne 0) {
                            throw "Unable to retrieve Odoo image"
                        }

                        Write-Host ""

                        Write-Host "Module Deployment Job"

                        kubectl get job odoo-module-deploy -n $env:NAMESPACE

                        if ($LASTEXITCODE -ne 0) {
                            throw "Unable to retrieve module deployment Job"
                        }

                        Write-Host "Deployment verification successful"
                    '''
                }
            }
        }
    }

    // ==============================================
    // POST BUILD ACTIONS
    // ==============================================

    post {

        always {

            echo 'Archiving PostgreSQL backup'

            archiveArtifacts(
                artifacts: 'db-backup/*.sql.gz',
                allowEmptyArchive: true,
                fingerprint: true
            )
        }

        success {
            echo 'Odoo 18 custom addons deployment successful!'
        }

        failure {
            echo 'Odoo deployment failed. Check console output and database backup.'
        }
    }
}
