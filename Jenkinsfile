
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
            description: 'Comma-separated Odoo module names without spaces'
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
                        error(
                            'Invalid module names. Use comma-separated names without spaces.'
                        )
                    }

                    env.MODULE_ACTION =
                        params.ACTION == 'INSTALL' ? '-i' : '-u'

                    env.IMAGE =
                        "${env.DOCKER_IMAGE}:build-${env.BUILD_NUMBER}"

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

                    $tools = @(
                        "docker",
                        "kubectl",
                        "git"
                    )

                    foreach ($tool in $tools) {

                        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
                            throw "$tool is not available in Jenkins PATH"
                        }

                        Write-Host "$tool is available"
                    }

                    Write-Host "Checking Docker"

                    $output = & docker --version 2>&1
                    $rc = $LASTEXITCODE
                    $output | ForEach-Object { Write-Host "$_" }

                    if ($rc -ne 0) {
                        throw "Docker check failed"
                    }

                    Write-Host "Checking Kubernetes"

                    $output = & kubectl version --client 2>&1
                    $rc = $LASTEXITCODE
                    $output | ForEach-Object { Write-Host "$_" }

                    if ($rc -ne 0) {
                        throw "kubectl check failed"
                    }

                    Write-Host "Windows environment verification successful"
                '''
            }
        }

        // ==========================================
        // 4. FIND DOCKERFILE AND BUILD IMAGE
        // ==========================================

        stage('Build Docker Image') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    Write-Host "Searching for Dockerfile"

                    $rootDockerfile = Join-Path `
                        $env:WORKSPACE "Dockerfile"

                    $dockerFolderFile = Join-Path `
                        $env:WORKSPACE "docker/Dockerfile"

                    if (Test-Path $rootDockerfile) {

                        $dockerfile = $rootDockerfile

                    }
                    elseif (Test-Path $dockerFolderFile) {

                        $dockerfile = $dockerFolderFile

                    }
                    else {

                        $found = @(
                            Get-ChildItem `
                                -Path $env:WORKSPACE `
                                -Filter Dockerfile `
                                -File `
                                -Recurse |
                            Where-Object {
                                $_.FullName -notmatch '\\\\(@tmp|\\.git)\\\\'
                            }
                        )

                        if ($found.Count -eq 1) {

                            $dockerfile = $found[0].FullName

                        }
                        elseif ($found.Count -gt 1) {

                            throw "Multiple Dockerfiles found. Keep one in the root or docker folder."

                        }
                        else {

                            throw "Dockerfile not found in GitHub repository."

                        }
                    }

                    Write-Host "Dockerfile found: $dockerfile"

                    Write-Host "Build context: $env:WORKSPACE"

                    Write-Host "Building image: $env:IMAGE"

                    $output = & docker build `
                        --pull `
                        -t $env:IMAGE `
                        -f $dockerfile `
                        $env:WORKSPACE 2>&1

                    $rc = $LASTEXITCODE

                    $output | ForEach-Object {
                        Write-Host "$_"
                    }

                    if ($rc -ne 0) {
                        throw "Docker build failed with exit code $rc"
                    }

                    Write-Host "Docker image build successful"
                '''
            }
        }

        // ==========================================
        // 5. PUSH IMAGE TO DOCKER HUB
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
                                & docker login `
                                    -u $env:DOCKER_USER `
                                    --password-stdin

                            $rc = $LASTEXITCODE

                            if ($rc -ne 0) {
                                throw "Docker Hub login failed"
                            }

                            Write-Host "Pushing image: $env:IMAGE"

                            $output = & docker push $env:IMAGE 2>&1

                            $rc = $LASTEXITCODE

                            $output | ForEach-Object {
                                Write-Host "$_"
                            }

                            if ($rc -ne 0) {
                                throw "Docker image push failed"
                            }

                            Write-Host "Docker image pushed successfully"

                        }
                        finally {

                            & docker logout 2>&1 |
                                ForEach-Object {
                                    Write-Host "$_"
                                }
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

                        # ==================================
                        # KUBECTL HELPER
                        # ==================================

                        function Invoke-Kubectl {

                            param(
                                [string[]]$Arguments
                            )

                            $output = & kubectl @Arguments 2>&1

                            $rc = $LASTEXITCODE

                            $output | ForEach-Object {
                                Write-Host "$_"
                            }

                            if ($rc -ne 0) {

                                throw "kubectl failed with exit code $rc : $($Arguments -join ' ')"

                            }

                            return ($output -join "`n")
                        }

                        # ==================================
                        # INITIALIZE VARIABLES
                        # ==================================

                        $backupDirectory = Join-Path `
                            $env:WORKSPACE "db-backup"

                        New-Item `
                            -ItemType Directory `
                            -Path $backupDirectory `
                            -Force | Out-Null

                        $backupFile = Join-Path `
                            $backupDirectory `
                            "$($env:DATABASE_NAME)-$($env:BUILD_NUMBER).sql.gz"

                        $remoteBackup = `
                            "/tmp/odoo-backup-$($env:BUILD_NUMBER).sql.gz"

                        $originalReplicas = 1

                        $deploymentScaledDown = $false

                        $postgresPodName = $null

                        try {

                            Write-Host "=================================="
                            Write-Host "KUBERNETES DEPLOYMENT"
                            Write-Host "=================================="

                            # ==================================
                            # VERIFY KUBERNETES
                            # ==================================

                            Write-Host "Checking Kubernetes connection"

                            Invoke-Kubectl @(
                                "cluster-info"
                            )

                            Write-Host "Checking Odoo deployment"

                            Invoke-Kubectl @(
                                "get",
                                "deployment",
                                "odoo",
                                "-n",
                                $env:NAMESPACE
                            )

                            Write-Host "Checking PostgreSQL deployment"

                            Invoke-Kubectl @(
                                "get",
                                "deployment",
                                "postgres",
                                "-n",
                                $env:NAMESPACE
                            )

                            # ==================================
                            # FIND POSTGRESQL POD
                            # ==================================

                            Write-Host "Finding PostgreSQL pod"

                            $postgresJson = Invoke-Kubectl @(
                                "get",
                                "deployment",
                                "postgres",
                                "-n",
                                $env:NAMESPACE,
                                "-o",
                                "json"
                            )

                            $postgresDeployment = $postgresJson |
                                ConvertFrom-Json

                            $selector = $postgresDeployment.spec.selector.matchLabels

                            $selectorString = (
                                $selector.PSObject.Properties |
                                ForEach-Object {
                                    "$($_.Name)=$($_.Value)"
                                }
                            ) -join ","

                            if ([string]::IsNullOrWhiteSpace($selectorString)) {
                                throw "PostgreSQL selector is empty"
                            }

                            $podsJson = Invoke-Kubectl @(
                                "get",
                                "pods",
                                "-n",
                                $env:NAMESPACE,
                                "-l",
                                $selectorString,
                                "-o",
                                "json"
                            )

                            $pods = $podsJson | ConvertFrom-Json

                            $postgresPod = $pods.items |
                                Where-Object {
                                    $_.status.phase -eq "Running"
                                } |
                                Select-Object -First 1

                            if (-not $postgresPod) {
                                throw "No running PostgreSQL pod found"
                            }

                            $postgresPodName = $postgresPod.metadata.name

                            Write-Host "PostgreSQL pod: $postgresPodName"

                            # ==================================
                            # DATABASE BACKUP
                            # ==================================

                            Write-Host "Creating PostgreSQL backup"

                            $remoteCommand = `
                                'pg_dump -U "$POSTGRES_USER" -d "' +
                                $env:DATABASE_NAME +
                                '" | gzip > "' +
                                $remoteBackup +
                                '"'

                            Invoke-Kubectl @(
                                "exec",
                                $postgresPodName,
                                "-n",
                                $env:NAMESPACE,
                                "--",
                                "sh",
                                "-c",
                                $remoteCommand
                            )

                            Write-Host "Copying backup to Jenkins"

                            Invoke-Kubectl @(
                                "cp",
                                "$($env:NAMESPACE)/${postgresPodName}:$remoteBackup",
                                $backupFile
                            )

                            if (-not (Test-Path $backupFile)) {
                                throw "Database backup file was not created"
                            }

                            if ((Get-Item $backupFile).Length -eq 0) {
                                throw "Database backup is empty"
                            }

                            # Validate gzip header

                            $gzipStream = [System.IO.File]::OpenRead($backupFile)

                            try {

                                $header = New-Object byte[] 2

                                [void]$gzipStream.Read($header, 0, 2)

                                if (
                                    $header[0] -ne 31 -or
                                    $header[1] -ne 139
                                ) {
                                    throw "Invalid gzip backup file"
                                }

                            }
                            finally {

                                $gzipStream.Dispose()

                            }

                            Write-Host "PostgreSQL backup completed"

                            Write-Host "Backup file: $backupFile"

                            # ==================================
                            # GET ORIGINAL ODOO REPLICAS
                            # ==================================

                            $odooJson = Invoke-Kubectl @(
                                "get",
                                "deployment",
                                "odoo",
                                "-n",
                                $env:NAMESPACE,
                                "-o",
                                "json"
                            )

                            $odooDeployment = $odooJson |
                                ConvertFrom-Json

                            $originalReplicas = [int]$odooDeployment.spec.replicas

                            Write-Host "Original Odoo replicas: $originalReplicas"

                            $odooSelector = $odooDeployment.spec.selector.matchLabels

                            $odooSelectorString = (
                                $odooSelector.PSObject.Properties |
                                ForEach-Object {
                                    "$($_.Name)=$($_.Value)"
                                }
                            ) -join ","

                            # ==================================
                            # STOP ODOO
                            # ==================================

                            Write-Host "Stopping Odoo application"

                            Invoke-Kubectl @(
                                "scale",
                                "deployment/odoo",
                                "-n",
                                $env:NAMESPACE,
                                "--replicas=0"
                            )

                            $deploymentScaledDown = $true

                            # Wait for Odoo pods to terminate

                            $deadline = (Get-Date).AddMinutes(5)

                            do {

                                $remainingJson = Invoke-Kubectl @(
                                    "get",
                                    "pods",
                                    "-n",
                                    $env:NAMESPACE,
                                    "-l",
                                    $odooSelectorString,
                                    "-o",
                                    "json"
                                )

                                $remaining = $remainingJson |
                                    ConvertFrom-Json

                                $activePods = @(
                                    $remaining.items |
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

                            # ==================================
                            # DELETE PREVIOUS JOB
                            # ==================================

                            Write-Host "Deleting previous module Job"

                            Invoke-Kubectl @(
                                "delete",
                                "job",
                                "odoo-module-deploy",
                                "-n",
                                $env:NAMESPACE,
                                "--ignore-not-found=true",
                                "--wait=true"
                            )

                            # ==================================
                            # PREPARE JOB MANIFEST
                            # ==================================

                            $jobTemplate = Join-Path `
                                $env:WORKSPACE `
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

                            $tempJobFile = Join-Path `
                                $env:WORKSPACE `
                                "odoo-module-job-generated.yaml"

                            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

                            [System.IO.File]::WriteAllText(
                                $tempJobFile,
                                $jobYaml,
                                $utf8NoBom
                            )

                            Write-Host "Generated Job manifest"

                            # ==================================
                            # APPLY MODULE JOB
                            # ==================================

                            Invoke-Kubectl @(
                                "apply",
                                "-f",
                                $tempJobFile
                            )

                            # ==================================
                            # WAIT FOR MODULE JOB
                            # ==================================

                            Write-Host "Waiting for Odoo module operation"

                            try {

                                Invoke-Kubectl @(
                                    "wait",
                                    "--for=condition=complete",
                                    "job/odoo-module-deploy",
                                    "-n",
                                    $env:NAMESPACE,
                                    "--timeout=1800s"
                                )

                            }
                            catch {

                                Write-Host "Module Job failed. Collecting logs."

                                Invoke-Kubectl @(
                                    "logs",
                                    "job/odoo-module-deploy",
                                    "-n",
                                    $env:NAMESPACE
                                )

                                throw "Odoo module deployment Job failed"
                            }

                            # ==================================
                            # DISPLAY JOB LOGS
                            # ==================================

                            Write-Host "Module deployment logs"

                            Invoke-Kubectl @(
                                "logs",
                                "job/odoo-module-deploy",
                                "-n",
                                $env:NAMESPACE
                            )

                            # ==================================
                            # UPDATE ODOO IMAGE
                            # ==================================

                            Write-Host "Updating Odoo image"

                            Invoke-Kubectl @(
                                "set",
                                "image",
                                "deployment/odoo",
                                "odoo=$($env:IMAGE)",
                                "-n",
                                $env:NAMESPACE
                            )

                            # ==================================
                            # RESTORE ORIGINAL REPLICAS
                            # ==================================

                            Write-Host "Restoring Odoo replicas"

                            Invoke-Kubectl @(
                                "scale",
                                "deployment/odoo",
                                "-n",
                                $env:NAMESPACE,
                                "--replicas=$originalReplicas"
                            )

                            Invoke-Kubectl @(
                                "rollout",
                                "status",
                                "deployment/odoo",
                                "-n",
                                $env:NAMESPACE,
                                "--timeout=600s"
                            )

                            $deploymentScaledDown = $false

                            Write-Host "Odoo deployment completed successfully"

                        }
                        finally {

                            # ==================================
                            # RECOVER ODOO AFTER FAILURE
                            # ==================================

                            if ($deploymentScaledDown) {

                                Write-Host "Restoring original Odoo replicas"

                                kubectl scale deployment/odoo `
                                    -n $env:NAMESPACE `
                                    --replicas=$originalReplicas

                                if ($LASTEXITCODE -ne 0) {

                                    Write-Warning "Automatic Odoo replica restoration failed"

                                }
                                else {

                                    kubectl rollout status deployment/odoo `
                                        -n $env:NAMESPACE `
                                        --timeout=600s

                                    if ($LASTEXITCODE -ne 0) {
                                        Write-Warning "Odoo recovery rollout needs investigation"
                                    }

                                }
                            }

                            # ==================================
                            # REMOVE REMOTE TEMPORARY BACKUP
                            # ==================================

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

                        function Invoke-Kubectl {

                            param(
                                [string[]]$Arguments
                            )

                            $output = & kubectl @Arguments 2>&1

                            $rc = $LASTEXITCODE

                            $output | ForEach-Object {
                                Write-Host "$_"
                            }

                            if ($rc -ne 0) {
                                throw "kubectl command failed: $($Arguments -join ' ')"
                            }
                        }

                        Write-Host "=================================="
                        Write-Host "VERIFYING ODOO DEPLOYMENT"
                        Write-Host "=================================="

                        # ODOO PODS

                        Write-Host "Checking Odoo pods"

                        Invoke-Kubectl @(
                            "get",
                            "pods",
                            "-n",
                            $env:NAMESPACE,
                            "-o",
                            "wide"
                        )

                        # ODOO DEPLOYMENT

                        Write-Host "Checking Odoo deployment"

                        Invoke-Kubectl @(
                            "get",
                            "deployment",
                            "odoo",
                            "-n",
                            $env:NAMESPACE
                        )

                        # DOCKER IMAGE

                        Write-Host "Checking deployed Docker image"

                        Invoke-Kubectl @(
                            "get",
                            "deployment",
                            "odoo",
                            "-n",
                            $env:NAMESPACE,
                            "-o",
                            'jsonpath={.spec.template.spec.containers[?(@.name=="odoo")].image}'
                        )

                        # MODULE JOB

                        Write-Host "Checking module deployment Job"

                        Invoke-Kubectl @(
                            "get",
                            "job",
                            "odoo-module-deploy",
                            "-n",
                            $env:NAMESPACE
                        )

                        Write-Host "Deployment verification completed"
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
                ODOO 18 DEPLOYMENT SUCCESSFUL
                ==================================
            '''
        }

        failure {

            echo '''
                ==================================
                ODOO 18 DEPLOYMENT FAILED
                ==================================
                Check Jenkins Console Output.
                Check Kubernetes pod logs.
                Verify the PostgreSQL backup.
                ==================================
            '''
        }
    }
}
