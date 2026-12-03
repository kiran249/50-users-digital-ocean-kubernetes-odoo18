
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
            description: 'INSTALL = -i, UPGRADE = -u'
        )
    }

    environment {
        // GitHub
        GIT_REPO = 'https://github.com/kiran249/odoo18-custom-addons.git'
        GIT_BRANCH = 'main'

        // Docker Hub
        DOCKER_IMAGE = 'rkiranreddy0296/odoo18-custom-addons'

        // Kubernetes
        K8S_NAMESPACE = 'odoo18'
        K8S_DEPLOYMENT = 'odoo'
        K8S_CONTAINER = 'odoo'
        K8S_JOB = 'odoo-module-install'

        // PostgreSQL
        DB_SERVICE = 'postgres'
        DB_NAME = 'test-db'
        DB_SECRET = 'odoo-db-secret'
    }

    stages {

        // ================================================
        // 1. CHECKOUT SOURCE CODE
        // ================================================

        stage('Checkout') {
            steps {
                checkout([
                    $class: 'GitSCM',
                    branches: [[name: "*/${GIT_BRANCH}"]],
                    userRemoteConfigs: [[
                        url: GIT_REPO,
                        credentialsId: 'github-credentials'
                    ]]
                ])

                powershell '''
                    $ErrorActionPreference = "Stop"

                    Write-Host "GitHub checkout completed."
                    Write-Host "Workspace: $env:WORKSPACE"

                    $requiredPaths = @(
                        "docker/Dockerfile",
                        "custom-addons",
                        "k8s"
                    )

                    foreach ($path in $requiredPaths) {
                        if (!(Test-Path $path)) {
                            throw "Required path missing: $path"
                        }
                    }

                    Write-Host "Custom addons:"
                    Get-ChildItem custom-addons -Directory
                '''
            }
        }

        // ================================================
        // 2. VALIDATE MODULES
        // ================================================

        stage('Validate') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    if ([string]::IsNullOrWhiteSpace($env:MODULES)) {
                        throw "MODULES cannot be empty."
                    }

                    if ($env:MODULES -notmatch '^[a-zA-Z0-9_,.-]+$') {
                        throw "Invalid module names."
                    }

                    if ($env:ACTION -notin @("INSTALL", "UPGRADE")) {
                        throw "Invalid action."
                    }

                    $modules = $env:MODULES -split ','

                    foreach ($module in $modules) {
                        $module = $module.Trim()

                        if ([string]::IsNullOrWhiteSpace($module)) {
                            throw "Empty module name found."
                        }

                        $manifest = Join-Path "custom-addons" "$module/__manifest__.py"

                        if (!(Test-Path $manifest)) {
                            throw "Odoo module manifest not found: $manifest"
                        }

                        Write-Host "Validated module: $module"
                    }

                    Write-Host "Action: $env:ACTION"
                    Write-Host "Module validation successful."
                '''
            }
        }

        // ================================================
        // 3. CHECK DOCKER AND KUBERNETES
        // ================================================

        stage('Environment Check') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    $docker = "C:\\Program Files\\Docker\\Docker\\resources\\bin\\docker.exe"

                    if (!(Test-Path $docker)) {
                        throw "Docker executable not found."
                    }

                    if (!(Get-Command kubectl -ErrorAction SilentlyContinue)) {
                        throw "kubectl not found in PATH."
                    }

                    if (!(Get-Command git -ErrorAction SilentlyContinue)) {
                        throw "Git not found in PATH."
                    }

                    & $docker version

                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker Engine is unavailable."
                    }

                    kubectl version --client

                    if ($LASTEXITCODE -ne 0) {
                        throw "kubectl is unavailable."
                    }

                    Write-Host "Environment check successful."
                '''
            }
        }

        // ================================================
        // 4. BUILD DOCKER IMAGE
        // ================================================

        stage('Build Docker Image') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    $docker = "C:\\Program Files\\Docker\\Docker\\resources\\bin\\docker.exe"

                    $imageTag = "$env:DOCKER_IMAGE`:$env:BUILD_NUMBER"
                    $latestTag = "$env:DOCKER_IMAGE`:latest"

                    Write-Host "Building: $imageTag"

                    $process = Start-Process `
                        -FilePath $docker `
                        -ArgumentList @(
                            "build",
                            "-t", $imageTag,
                            "-t", $latestTag,
                            "-f", "docker/Dockerfile",
                            "."
                        ) `
                        -Wait `
                        -PassThru `
                        -NoNewWindow

                    if ($process.ExitCode -ne 0) {
                        throw "Docker image build failed."
                    }

                    Write-Host "Docker image build successful."

                    & $docker image inspect $imageTag

                    if ($LASTEXITCODE -ne 0) {
                        throw "Built Docker image could not be inspected."
                    }
                '''
            }
        }

        // ================================================
        // 5. DOCKER HUB LOGIN
        // ================================================

        stage('Docker Hub Login') {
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

                        $docker = "C:\\Program Files\\Docker\\Docker\\resources\\bin\\docker.exe"

                        $env:DOCKER_EXE = $docker

                        # This is the cmd.exe login method
                        # successfully tested with your Jenkins service.

                        $cmd = 'echo %DOCKER_TOKEN%| "%DOCKER_EXE%" login --username "%DOCKER_USER%" --password-stdin'

                        $process = Start-Process `
                            -FilePath "cmd.exe" `
                            -ArgumentList "/d", "/s", "/c", "`"$cmd`"" `
                            -Wait `
                            -PassThru `
                            -NoNewWindow

                        if ($process.ExitCode -ne 0) {
                            throw "Docker Hub authentication failed."
                        }

                        Write-Host "Docker Hub login successful."
                    '''
                }
            }
        }

        // ================================================
        // 6. PUSH IMAGE TO DOCKER HUB
        // ================================================

        stage('Push Docker Image') {
            steps {
                powershell '''
                    $ErrorActionPreference = "Stop"

                    $docker = "C:\\Program Files\\Docker\\Docker\\resources\\bin\\docker.exe"

                    $imageTag = "$env:DOCKER_IMAGE`:$env:BUILD_NUMBER"
                    $latestTag = "$env:DOCKER_IMAGE`:latest"

                    foreach ($image in @($imageTag, $latestTag)) {

                        Write-Host "Pushing image: $image"

                        $process = Start-Process `
                            -FilePath $docker `
                            -ArgumentList @("push", $image) `
                            -Wait `
                            -PassThru `
                            -NoNewWindow

                        if ($process.ExitCode -ne 0) {
                            throw "Docker push failed: $image"
                        }
                    }

                    Write-Host "Docker images pushed successfully."
                '''
            }
        }

        // ================================================
        // 7. POSTGRESQL BACKUP AND MODULE JOB
        // ================================================

        stage('Kubernetes Module Deployment') {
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

                        $namespace = $env:K8S_NAMESPACE
                        $dbName = $env:DB_NAME
                        $dbService = $env:DB_SERVICE
                        $secret = $env:DB_SECRET
                        $jobName = $env:K8S_JOB

                        $image = "$env:DOCKER_IMAGE`:$env:BUILD_NUMBER"

                        # --------------------------------
                        # Kubernetes connection
                        # --------------------------------

                        Write-Host "Checking Kubernetes connection..."

                        kubectl cluster-info

                        if ($LASTEXITCODE -ne 0) {
                            throw "Kubernetes connection failed."
                        }

                        # --------------------------------
                        # Validate namespace and resources
                        # --------------------------------

                        kubectl get namespace $namespace

                        if ($LASTEXITCODE -ne 0) {
                            throw "Kubernetes namespace not found."
                        }

                        kubectl get deployment $env:K8S_DEPLOYMENT -n $namespace

                        if ($LASTEXITCODE -ne 0) {
                            throw "Odoo Deployment not found."
                        }

                        kubectl get service $dbService -n $namespace

                        if ($LASTEXITCODE -ne 0) {
                            throw "PostgreSQL Service not found."
                        }

                        kubectl get secret $secret -n $namespace

                        if ($LASTEXITCODE -ne 0) {
                            throw "Database Secret not found."
                        }

                        # --------------------------------
                        # Find PostgreSQL pod
                        # --------------------------------

                        $postgresPod = kubectl get pods `
                            -n $namespace `
                            -l app=postgres `
                            -o jsonpath='{.items[0].metadata.name}'

                        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($postgresPod)) {
                            throw "PostgreSQL Pod not found. Check app=postgres label."
                        }

                        Write-Host "PostgreSQL Pod: $postgresPod"

                        # --------------------------------
                        # Read database username
                        # --------------------------------

                        $dbUserEncoded = kubectl get secret $secret `
                            -n $namespace `
                            -o jsonpath='{.data.POSTGRES_USER}'

                        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($dbUserEncoded)) {
                            throw "POSTGRES_USER not found in Secret."
                        }

                        $dbUser = [System.Text.Encoding]::UTF8.GetString(
                            [System.Convert]::FromBase64String($dbUserEncoded)
                        )

                        # --------------------------------
                        # Create backup directory
                        # --------------------------------

                        $backupDir = Join-Path $env:WORKSPACE "backups"

                        New-Item `
                            -ItemType Directory `
                            -Force `
                            -Path $backupDir | Out-Null

                        $backupFile = Join-Path $backupDir "test-db-build-$env:BUILD_NUMBER.dump"

                        # --------------------------------
                        # PostgreSQL backup
                        # --------------------------------

                        Write-Host "Starting PostgreSQL backup..."

                        $kubectl = (Get-Command kubectl).Source

                        $backupProcess = Start-Process `
                            -FilePath $kubectl `
                            -ArgumentList @(
                                "exec",
                                "-n", $namespace,
                                $postgresPod,
                                "--",
                                "pg_dump",
                                "-Fc",
                                "-U", $dbUser,
                                "-d", $dbName
                            ) `
                            -RedirectStandardOutput $backupFile `
                            -Wait `
                            -PassThru `
                            -NoNewWindow

                        if ($backupProcess.ExitCode -ne 0) {
                            throw "PostgreSQL backup failed."
                        }

                        if (!(Test-Path $backupFile)) {
                            throw "Backup file was not created."
                        }

                        if ((Get-Item $backupFile).Length -eq 0) {
                            throw "Backup file is empty."
                        }

                        Write-Host "PostgreSQL backup completed."
                        Write-Host "Backup: $backupFile"

                        # --------------------------------
                        # Select Odoo module action
                        # --------------------------------

                        if ($env:ACTION -eq "INSTALL") {
                            $moduleFlag = "-i"
                        }
                        else {
                            $moduleFlag = "-u"
                        }

                        $modules = $env:MODULES

                        Write-Host "Odoo action: $moduleFlag"
                        Write-Host "Modules: $modules"
                        Write-Host "Image: $image"

                        # --------------------------------
                        # Delete previous Job
                        # --------------------------------

                        kubectl delete job $jobName `
                            -n $namespace `
                            --ignore-not-found

                        if ($LASTEXITCODE -ne 0) {
                            throw "Could not delete previous module Job."
                        }

                        # --------------------------------
                        # Generate Kubernetes Job YAML
                        # --------------------------------

                        $jobYaml = @"
apiVersion: batch/v1
kind: Job
metadata:
  name: $jobName
  namespace: $namespace
spec:
  backoffLimit: 0
  activeDeadlineSeconds: 1800
  template:
    spec:
      restartPolicy: Never
      containers:
        - name: odoo-module-install
          image: $image
          imagePullPolicy: Always
          args:
            - "-d"
            - "$dbName"
            - "$moduleFlag"
            - "$modules"
            - "--stop-after-init"
            - "--db_host=$dbService"
            - "--db_port=5432"
            - "--db_user=`$(DB_USER)"
            - "--db_password=`$(DB_PASSWORD)"
            - "--addons-path=/mnt/extra-addons,/usr/lib/python3/dist-packages/odoo/addons"
          env:
            - name: DB_USER
              valueFrom:
                secretKeyRef:
                  name: $secret
                  key: POSTGRES_USER
            - name: DB_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: $secret
                  key: POSTGRES_PASSWORD
"@

                        $jobFile = Join-Path $env:WORKSPACE "odoo-module-job-generated.yaml"

                        Set-Content `
                            -Path $jobFile `
                            -Value $jobYaml `
                            -Encoding ASCII

                        Write-Host "Generated Kubernetes Job YAML:"

                        Get-Content $jobFile

                        # --------------------------------
                        # Validate generated YAML
                        # --------------------------------

                        if ($jobYaml -notmatch '--db_user=\$\(DB_USER\)') {
                            throw "DB_USER variable was not generated correctly."
                        }

                        if ($jobYaml -notmatch '--db_password=\$\(DB_PASSWORD\)') {
                            throw "DB_PASSWORD variable was not generated correctly."
                        }

                        # --------------------------------
                        # Apply module Job
                        # --------------------------------

                        kubectl apply -f $jobFile

                        if ($LASTEXITCODE -ne 0) {
                            throw "Failed to create Odoo module Job."
                        }

                        # --------------------------------
                        # Wait for Job completion
                        # --------------------------------

                        Write-Host "Waiting for Odoo module operation..."

                        kubectl wait `
                            --for=condition=complete `
                            "job/$jobName" `
                            -n $namespace `
                            --timeout=1800s

                        if ($LASTEXITCODE -ne 0) {

                            Write-Host "Module Job did not complete successfully."

                            $jobPod = kubectl get pods `
                                -n $namespace `
                                -l "job-name=$jobName" `
                                -o jsonpath='{.items[0].metadata.name}'

                            if ($jobPod) {
                                Write-Host "Odoo Job logs:"
                                kubectl logs $jobPod -n $namespace
                            }

                            throw "Odoo module installation or upgrade failed."
                        }

                        # --------------------------------
                        # Display successful Job logs
                        # --------------------------------

                        $jobPod = kubectl get pods `
                            -n $namespace `
                            -l "job-name=$jobName" `
                            -o jsonpath='{.items[0].metadata.name}'

                        if ($jobPod) {
                            kubectl logs $jobPod -n $namespace
                        }

                        Write-Host "Odoo module operation completed successfully."
                    '''
                }
            }
        }

        // ================================================
        // 8. UPDATE ODOO DEPLOYMENT
        // ================================================

        stage('Update Odoo Deployment') {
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

                        $namespace = $env:K8S_NAMESPACE
                        $deployment = $env:K8S_DEPLOYMENT
                        $container = $env:K8S_CONTAINER

                        $image = "$env:DOCKER_IMAGE`:$env:BUILD_NUMBER"

                        Write-Host "Updating Odoo Deployment..."
                        Write-Host "Image: $image"

                        kubectl set image `
                            "deployment/$deployment" `
                            "$container=$image" `
                            -n $namespace

                        if ($LASTEXITCODE -ne 0) {
                            throw "Failed to update Odoo Deployment image."
                        }

                        Write-Host "Waiting for Odoo rollout..."

                        kubectl rollout status `
                            "deployment/$deployment" `
                            -n $namespace `
                            --timeout=600s

                        if ($LASTEXITCODE -ne 0) {
                            throw "Odoo Deployment rollout failed."
                        }

                        Write-Host "Odoo Deployment updated successfully."
                    '''
                }
            }
        }

        // ================================================
        // 9. DEPLOYMENT VERIFICATION
        // ================================================

        stage('Deployment Verification') {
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

                        $namespace = $env:K8S_NAMESPACE

                        Write-Host "================================"
                        Write-Host "ODOO DEPLOYMENT STATUS"
                        Write-Host "================================"

                        kubectl get deployment odoo -n $namespace

                        if ($LASTEXITCODE -ne 0) {
                            throw "Could not retrieve Odoo Deployment."
                        }

                        Write-Host "================================"
                        Write-Host "ODOO PODS"
                        Write-Host "================================"

                        kubectl get pods -n $namespace -o wide

                        Write-Host "================================"
                        Write-Host "POSTGRESQL PODS"
                        Write-Host "================================"

                        kubectl get pods -n $namespace -l app=postgres

                        Write-Host "================================"
                        Write-Host "MODULE INSTALLATION JOB"
                        Write-Host "================================"

                        kubectl get job $env:K8S_JOB -n $namespace

                        if ($LASTEXITCODE -ne 0) {
                            throw "Could not retrieve module Job."
                        }

                        Write-Host "Deployment verification completed."
                    '''
                }
            }
        }
    }

    // ================================================
    // POST BUILD ACTIONS
    // ================================================

    post {

        always {
            archiveArtifacts(
                artifacts: 'backups/*.dump',
                allowEmptyArchive: true
            )

            powershell '''
                $docker = "C:\\Program Files\\Docker\\Docker\\resources\\bin\\docker.exe"

                if (Test-Path $docker) {
                    & $docker logout

                    Write-Host "Docker Hub logout completed."
                }
            '''
        }

        success {
            echo 'SUCCESS: Odoo 18 custom-addons deployment completed.'
        }

        failure {
            echo 'FAILED: Odoo 18 deployment failed. Check the failed stage logs.'
        }

        aborted {
            echo 'ABORTED: Jenkins pipeline was stopped.'
        }
    }
}
