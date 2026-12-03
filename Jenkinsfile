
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
        GITHUB_CREDENTIALS = 'github-credentials'
        DOCKERHUB_CREDENTIALS = 'dockerhub-credentials-new'
        KUBECONFIG_CREDENTIALS = 'kubeconfig-odoo'

        GIT_REPOSITORY = 'https://github.com/kiran249/odoo18-custom-addons.git'
        GIT_BRANCH = 'main'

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
                    Write-Host "Repository checkout completed."
                    Write-Host "Workspace: $env:WORKSPACE"
                    Get-ChildItem
                '''
            }
        }

        stage('Validate Parameters') {
            steps {
                script {
                    def modules = params.MODULES.trim()

                    if (!modules) {
                        error('MODULES parameter cannot be empty.')
                    }

                    if (!(modules ==~ /[a-zA-Z0-9_]+(,[a-zA-Z0-9_]+)*/)) {
                        error('Invalid module names. Use comma-separated names without spaces.')
                    }

                    env.MODULE_LIST = modules

                    env.ODOO_ACTION =
                        params.ACTION == 'INSTALL' ? '-i' : '-u'

                    env.IMAGE_TAG = "build-${BUILD_NUMBER}"
                    env.IMAGE_FULL = "${DOCKER_IMAGE}:${IMAGE_TAG}"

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

                    if (!(Test-Path "k8s/odoo-module-job.yaml")) {
                        throw "k8s/odoo-module-job.yaml not found."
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
                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker is not available."
                    }

                    kubectl version --client
                    if ($LASTEXITCODE -ne 0) {
                        throw "kubectl is not available."
                    }

                    git --version
                    if ($LASTEXITCODE -ne 0) {
                        throw "Git is not available."
                    }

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

                    $process = Start-Process `
                        -FilePath "docker" `
                        -ArgumentList @(
                            "build",
                            "-t",
                            $env:IMAGE_FULL,
                            "-f",
                            "docker/Dockerfile",
                            "."
                        ) `
                        -NoNewWindow `
                        -Wait `
                        -PassThru `
                        -RedirectStandardOutput $stdoutFile `
                        -RedirectStandardError $stderrFile

                    if (Test-Path $stdoutFile) {
                        Get-Content $stdoutFile
                    }

                    if (Test-Path $stderrFile) {
                        Get-Content $stderrFile
                    }

                    if ($process.ExitCode -ne 0) {
                        throw "Docker image build failed."
                    }

                    docker image inspect $env:IMAGE_FULL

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
                        credentialsId: 'dockerhub-credentials-new',
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_TOKEN'
                    )
                ]) {
                    powershell '''
                        $ErrorActionPreference = "Stop"

                        $psi = New-Object System.Diagnostics.ProcessStartInfo

                        $psi.FileName = "docker"
                        $psi.Arguments = "login --username $env:DOCKER_USER --password-stdin"
                        $psi.UseShellExecute = $false
                        $psi.RedirectStandardInput = $true
                        $psi.RedirectStandardOutput = $true
                        $psi.RedirectStandardError = $true
                        $psi.CreateNoWindow = $true

                        $process = New-Object System.Diagnostics.Process
                        $process.StartInfo = $psi

                        [void]$process.Start()

                        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
                        $stderrTask = $process.StandardError.ReadToEndAsync()

                        $process.StandardInput.WriteLine($env:DOCKER_TOKEN)
                        $process.StandardInput.Close()

                        $process.WaitForExit()

                        $stdout = $stdoutTask.Result
                        $stderr = $stderrTask.Result

                        if ($stdout) {
                            Write-Host $stdout
                        }

                        if ($stderr) {
                            Write-Host $stderr
                        }

                        if ($process.ExitCode -ne 0) {
                            throw "Docker Hub authentication failed. Verify Jenkins PAT credential."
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

                    if (Test-Path $stdoutFile) {
                        Get-Content $stdoutFile
                    }

                    if (Test-Path $stderrFile) {
                        Get-Content $stderrFile
                    }

                    if ($process.ExitCode -ne 0) {
                        throw "Docker image push failed."
                    }

                    Write-Host "Docker image successfully pushed to Docker Hub."
                '''
            }
        }

        stage('Kubernetes Backup and Module Deployment') {
            steps {
                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    powershell '''
                        $ErrorActionPreference = "Stop"

                        $env:KUBECONFIG = $env:KUBECONFIG_FILE

                        function Invoke-Kubectl {
                            param(
                                [Parameter(Mandatory = $true)]
                                [string[]]$KubectlArgs
                            )

                            & kubectl @KubectlArgs

                            if ($LASTEXITCODE -ne 0) {
                                throw "kubectl command failed: kubectl $($KubectlArgs -join ' ')"
                            }
                        }

                        Write-Host "Checking Kubernetes context..."

                        Invoke-Kubectl @("config", "current-context")

                        Invoke-Kubectl @(
                            "get", "namespace", $env:K8S_NAMESPACE
                        )

                        Write-Host "Checking PostgreSQL and Odoo deployments..."

                        Invoke-Kubectl @(
                            "get", "deployment",
                            $env:POSTGRES_DEPLOYMENT,
                            "-n", $env:K8S_NAMESPACE
                        )

                        Invoke-Kubectl @(
                            "get", "deployment",
                            $env:ODOO_DEPLOYMENT,
                            "-n", $env:K8S_NAMESPACE
                        )

                        Write-Host "Checking PostgreSQL Secret..."

                        Invoke-Kubectl @(
                            "get", "secret",
                            $env:DB_SECRET,
                            "-n", $env:K8S_NAMESPACE
                        )

                        $dbUserEncoded = & kubectl get secret $env:DB_SECRET `
                            -n $env:K8S_NAMESPACE `
                            -o "jsonpath={.data.POSTGRES_USER}"

                        if ($LASTEXITCODE -ne 0 -or !$dbUserEncoded) {
                            throw "POSTGRES_USER not found in Kubernetes Secret."
                        }

                        $dbUser = [System.Text.Encoding]::UTF8.GetString(
                            [System.Convert]::FromBase64String($dbUserEncoded)
                        )

                        Write-Host "PostgreSQL username retrieved."

                        # Find the PostgreSQL pod.
                        # Confirm that your PostgreSQL pods use label app=postgres.

                        $postgresPod = & kubectl get pods `
                            -n $env:K8S_NAMESPACE `
                            -l "app=postgres" `
                            -o "jsonpath={.items[0].metadata.name}"

                        if ($LASTEXITCODE -ne 0 -or !$postgresPod) {
                            throw "PostgreSQL pod not found. Check its labels."
                        }

                        Write-Host "PostgreSQL pod: $postgresPod"

                        # Database backup
                        $backupPath = Join-Path $env:WORKSPACE $env:BACKUP_DIR

                        New-Item -ItemType Directory `
                            -Path $backupPath `
                            -Force | Out-Null

                        $backupFileName = "odoo-${env:BUILD_NUMBER}.dump"
                        $remoteBackup = "/tmp/$backupFileName"
                        $localBackup = Join-Path $backupPath $backupFileName

                        Write-Host "Creating PostgreSQL backup..."

                        $dumpCommand = "pg_dump -U '$dbUser' -d '$env:DATABASE_NAME' -Fc -f '$remoteBackup'"

                        Invoke-Kubectl @(
                            "exec",
                            $postgresPod,
                            "-n", $env:K8S_NAMESPACE,
                            "--",
                            "sh",
                            "-c",
                            $dumpCommand
                        )

                        Write-Host "Copying backup to Jenkins workspace..."

                        Invoke-Kubectl @(
                            "cp",
                            "$($env:K8S_NAMESPACE)/${postgresPod}:$remoteBackup",
                            $localBackup
                        )

                        if (!(Test-Path $localBackup)) {
                            throw "Database backup was not created."
                        }

                        $backupBytes = [System.IO.File]::ReadAllBytes($localBackup)

                        if (
                            $backupBytes.Length -lt 4 -or
                            [System.Text.Encoding]::ASCII.GetString($backupBytes, 0, 4) -ne "PGDM"
                        ) {
                            throw "PostgreSQL backup is not a valid custom-format dump."
                        }

                        Write-Host "Database backup completed: $localBackup"

                        # Read original Odoo replica count.
                        $replicaText = & kubectl get deployment `
                            $env:ODOO_DEPLOYMENT `
                            -n $env:K8S_NAMESPACE `
                            -o "jsonpath={.spec.replicas}"

                        if ($LASTEXITCODE -ne 0 -or !$replicaText) {
                            throw "Could not read Odoo replica count."
                        }

                        $originalReplicas = [int]$replicaText
                        $scaledDown = $false

                        try {
                            Write-Host "Scaling Odoo deployment to zero..."

                            Invoke-Kubectl @(
                                "scale",
                                "deployment",
                                $env:ODOO_DEPLOYMENT,
                                "--replicas=0",
                                "-n",
                                $env:K8S_NAMESPACE
                            )

                            $scaledDown = $true

                            Invoke-Kubectl @(
                                "rollout",
                                "status",
                                "deployment",
                                $env:ODOO_DEPLOYMENT,
                                "-n",
                                $env:K8S_NAMESPACE,
                                "--timeout=180s"
                            )

                            # Generate the Kubernetes Job manifest.

                            $jobTemplate = Get-Content `
                                $env:K8S_JOB_TEMPLATE `
                                -Raw

                            $jobManifest = $jobTemplate.
                                Replace("IMAGE_PLACEHOLDER", $env:IMAGE_FULL).
                                Replace("__MODULE_ACTION__", $env:ODOO_ACTION).
                                Replace("__MODULES__", $env:MODULE_LIST)

                            $generatedJob = Join-Path `
                                $env:WORKSPACE `
                                "odoo-module-job.generated.yaml"

                            Set-Content `
                                -Path $generatedJob `
                                -Value $jobManifest `
                                -Encoding UTF8

                            Write-Host "Deleting previous module Job if present..."

                            & kubectl delete job $env:K8S_JOB_NAME `
                                -n $env:K8S_NAMESPACE `
                                --ignore-not-found=true

                            if ($LASTEXITCODE -ne 0) {
                                throw "Could not delete previous Kubernetes Job."
                            }

                            Write-Host "Creating new Odoo module Job..."

                            Invoke-Kubectl @(
                                "apply",
                                "-f",
                                $generatedJob,
                                "-n",
                                $env:K8S_NAMESPACE
                            )

                            Write-Host "Waiting for Odoo module Job..."

                            Invoke-Kubectl @(
                                "wait",
                                "--for=condition=complete",
                                "job/$($env:K8S_JOB_NAME)",
                                "-n",
                                $env:K8S_NAMESPACE,
                                "--timeout=1800s"
                            )

                            Write-Host "Odoo module installation logs:"

                            Invoke-Kubectl @(
                                "logs",
                                "job/$($env:K8S_JOB_NAME)",
                                "-n",
                                $env:K8S_NAMESPACE
                            )

                            Write-Host "Updating Odoo Deployment image..."

                            Invoke-Kubectl @(
                                "set",
                                "image",
                                "deployment/$($env:ODOO_DEPLOYMENT)",
                                "odoo=$($env:IMAGE_FULL)",
                                "-n",
                                $env:K8S_NAMESPACE
                            )

                            Write-Host "Odoo module deployment completed."
                        }
                        finally {
                            if ($scaledDown) {
                                Write-Host "Restoring Odoo replicas: $originalReplicas"

                                & kubectl scale deployment $env:ODOO_DEPLOYMENT `
                                    --replicas=$originalReplicas `
                                    -n $env:K8S_NAMESPACE

                                if ($LASTEXITCODE -ne 0) {
                                    Write-Host "WARNING: Odoo replica restoration failed."
                                }
                            }

                            Write-Host "Removing temporary remote backup..."

                            & kubectl exec $postgresPod `
                                -n $env:K8S_NAMESPACE `
                                -- rm -f $remoteBackup

                            if ($LASTEXITCODE -ne 0) {
                                Write-Host "WARNING: Remote backup cleanup failed."
                            }
                        }
                    '''
                }
            }
        }

        stage('Verify Kubernetes Deployment') {
            steps {
                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    powershell '''
                        $ErrorActionPreference = "Stop"

                        $env:KUBECONFIG = $env:KUBECONFIG_FILE

                        Write-Host "Checking Odoo deployment rollout..."

                        kubectl rollout status deployment/odoo `
                            -n $env:K8S_NAMESPACE `
                            --timeout=300s

                        if ($LASTEXITCODE -ne 0) {
                            throw "Odoo deployment rollout failed."
                        }

                        Write-Host "Deployment status:"
                        kubectl get deployments -n $env:K8S_NAMESPACE

                        Write-Host "Pod status:"
                        kubectl get pods -n $env:K8S_NAMESPACE -o wide

                        Write-Host "Module Job status:"
                        kubectl get job odoo-module-install `
                            -n $env:K8S_NAMESPACE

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
                artifacts: 'db-backup/*.dump',
                allowEmptyArchive: true
            )

            echo 'Jenkins pipeline execution completed.'
        }
    }
}
