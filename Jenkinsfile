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
            defaultValue: 'just_todo,tbip_one2many_searchable',
            description: 'Comma-separated Odoo module names'
        )

        choice(
            name: 'ACTION',
            choices: ['INSTALL', 'UPGRADE'],
            description: 'Choose whether to install or upgrade modules'
        )
    }

    environment {
        GITHUB_REPO = 'https://github.com/kiran249/odoo18-custom-addons.git'
        GITHUB_BRANCH = 'main'

        DOCKER_IMAGE = 'rkiranreddy0296/odoo18-custom-addons'

        K8S_NAMESPACE = 'odoo18'
        K8S_DEPLOYMENT = 'odoo'
        K8S_CONTAINER = 'odoo'
        K8S_JOB = 'odoo-module-install'

        DB_SERVICE = 'postgres'
        DB_NAME = 'test-db'
        DB_SECRET = 'odoo-db-secret'

        DOCKER_EXE = 'C:\\Program Files\\Docker\\Docker\\resources\\bin\\docker.exe'
    }

    stages {

        stage('Checkout') {
            steps {
                echo 'Checking out source code from GitHub'

                checkout([
                    $class: 'GitSCM',
                    branches: [[name: "*/${GITHUB_BRANCH}"]],
                    userRemoteConfigs: [[
                        url: "${GITHUB_REPO}",
                        credentialsId: 'github-credentials'
                    ]]
                ])

                powershell '''
                    Write-Host "Repository checkout completed."
                    Write-Host "Current workspace: $env:WORKSPACE"
                    Write-Host "Current build: $env:BUILD_NUMBER"

                    if (!(Test-Path "custom-addons")) {
                        throw "custom-addons directory not found."
                    }

                    Get-ChildItem "custom-addons" -Directory |
                        Select-Object -ExpandProperty Name
                '''
            }
        }

        stage('Validate Modules') {
            steps {
                echo 'Validating selected Odoo modules'

                powershell '''
                    $modules = $env:MODULES -split ','

                    if (!$modules -or $modules.Count -eq 0) {
                        throw "No modules were selected."
                    }

                    foreach ($module in $modules) {
                        $module = $module.Trim()

                        if ($module -notmatch '^[A-Za-z0-9_]+$') {
                            throw "Invalid module name: $module"
                        }

                        $modulePath = Join-Path "custom-addons" $module
                        $manifest = Join-Path $modulePath "__manifest__.py"

                        if (!(Test-Path $modulePath -PathType Container)) {
                            throw "Module directory not found: $modulePath"
                        }

                        if (!(Test-Path $manifest -PathType Leaf)) {
                            throw "Odoo manifest not found: $manifest"
                        }

                        Write-Host "Validated module: $module"
                    }

                    Write-Host "All selected modules are valid."
                    Write-Host "Action: $env:ACTION"
                '''
            }
        }

        stage('Environment Check') {
            steps {
                echo 'Checking required tools'

                powershell '''
                    $docker = $env:DOCKER_EXE

                    if (!(Test-Path $docker)) {
                        throw "Docker executable not found: $docker"
                    }

                    & $docker version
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

                    Write-Host "Environment checks passed."
                '''
            }
        }

        stage('Build Docker Image') {
            steps {
                echo 'Building Odoo custom-addons Docker image'

                powershell '''
                    $docker = $env:DOCKER_EXE
                    $imageTag = "$env:DOCKER_IMAGE`:$env:BUILD_NUMBER"
                    $latestTag = "$env:DOCKER_IMAGE`:latest"

                    if (!(Test-Path "docker/Dockerfile")) {
                        throw "Dockerfile not found at docker/Dockerfile"
                    }

                    if (!(Test-Path "custom-addons")) {
                        throw "custom-addons directory not found."
                    }

                    Write-Host "Building image: $imageTag"

                    & $docker build `
                        -t $imageTag `
                        -t $latestTag `
                        -f "docker/Dockerfile" .

                    if ($LASTEXITCODE -ne 0) {
                        throw "Docker image build failed."
                    }

                    Write-Host "Docker image build completed."

                    # Verify that both module manifests exist inside the image.
                    & $docker run --rm `
                        --entrypoint sh `
                        $imageTag `
                        -c "test -f /mnt/extra-addons/just_todo/__manifest__.py && test -f /mnt/extra-addons/tbip_one2many_searchable/__manifest__.py"

                    if ($LASTEXITCODE -ne 0) {
                        throw "Expected custom modules were not found inside the Docker image. Check Docker build context and .dockerignore."
                    }

                    Write-Host "Custom modules verified inside Docker image."
                '''
            }
        }

        stage('Docker Hub Login') {
            steps {
                echo 'Authenticating with Docker Hub'

                withCredentials([
                    usernamePassword(
                        credentialsId: 'dockerhub-credentials-new',
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_TOKEN'
                    )
                ]) {
                    powershell '''
                        $env:DOCKER_EXE = $env:DOCKER_EXE

                        $cmd = 'echo %DOCKER_TOKEN%| "%DOCKER_EXE%" login --username "%DOCKER_USER%" --password-stdin'

                        $process = Start-Process `
                            -FilePath "cmd.exe" `
                            -ArgumentList "/d", "/s", "/c", "`"$cmd`"" `
                            -Wait `
                            -PassThru `
                            -NoNewWindow

                        if ($process.ExitCode -ne 0) {
                            throw "Docker Hub login failed."
                        }

                        Write-Host "Docker Hub login successful."
                    '''
                }
            }
        }

        stage('Push Docker Image') {
            steps {
                echo 'Pushing Docker images to Docker Hub'

                powershell '''
                    $docker = $env:DOCKER_EXE
                    $imageTag = "$env:DOCKER_IMAGE`:$env:BUILD_NUMBER"
                    $latestTag = "$env:DOCKER_IMAGE`:latest"

                    & $docker push $imageTag

                    if ($LASTEXITCODE -ne 0) {
                        throw "Failed to push build-number image."
                    }

                    & $docker push $latestTag

                    if ($LASTEXITCODE -ne 0) {
                        throw "Failed to push latest image."
                    }

                    Write-Host "Both Docker image tags pushed successfully."
                '''
            }
        }

        stage('Kubernetes Module Deployment') {
            steps {
                echo 'Deploying custom modules to Kubernetes'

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

                        $imageTag = "$env:DOCKER_IMAGE`:$env:BUILD_NUMBER"

                        $modules = ($env:MODULES -split ',' |
                            ForEach-Object { $_.Trim() }) -join ','

                        if ($env:ACTION -eq "INSTALL") {
                            $moduleFlag = "-i"
                        }
                        else {
                            $moduleFlag = "-u"
                        }

                        # Check Kubernetes connectivity.
                        kubectl cluster-info
                        if ($LASTEXITCODE -ne 0) {
                            throw "Cannot connect to Kubernetes cluster."
                        }

                        # Check namespace.
                        kubectl get namespace $namespace
                        if ($LASTEXITCODE -ne 0) {
                            throw "Kubernetes namespace $namespace does not exist."
                        }

                        # Check Odoo Deployment.
                        kubectl get deployment $env:K8S_DEPLOYMENT -n $namespace
                        if ($LASTEXITCODE -ne 0) {
                            throw "Odoo Deployment not found."
                        }

                        # Check database Service.
                        kubectl get service $dbService -n $namespace
                        if ($LASTEXITCODE -ne 0) {
                            throw "PostgreSQL Service not found."
                        }

                        # Check database Secret.
                        kubectl get secret $secret -n $namespace
                        if ($LASTEXITCODE -ne 0) {
                            throw "Database Secret not found."
                        }

                        # Check PostgreSQL pod.
                        $postgresPods = kubectl get pods `
                            -n $namespace `
                            -l app=postgres `
                            -o jsonpath='{.items[*].metadata.name}'

                        if ($LASTEXITCODE -ne 0 -or !$postgresPods) {
                            throw "No PostgreSQL pod found with label app=postgres. Check your PostgreSQL pod labels."
                        }

                        $postgresPod = ($postgresPods -split '\\s+')[0]

                        kubectl wait `
                            --for=condition=Ready `
                            "pod/$postgresPod" `
                            -n $namespace `
                            --timeout=180s

                        if ($LASTEXITCODE -ne 0) {
                            throw "PostgreSQL pod is not ready."
                        }

                        # Read database username from Kubernetes Secret.
                        $dbUserEncoded = kubectl get secret $secret `
                            -n $namespace `
                            -o jsonpath='{.data.POSTGRES_USER}'

                        if ($LASTEXITCODE -ne 0 -or !$dbUserEncoded) {
                            throw "POSTGRES_USER key not found in Kubernetes Secret."
                        }

                        $dbUser = [System.Text.Encoding]::UTF8.GetString(
                            [System.Convert]::FromBase64String($dbUserEncoded)
                        )

                        # Create backup directory.
                        $backupDir = Join-Path $env:WORKSPACE "backups"

                        New-Item -ItemType Directory `
                            -Force `
                            -Path $backupDir | Out-Null

                        $backupName = "odoo-$($env:BUILD_NUMBER)-$(Get-Date -Format 'yyyyMMdd-HHmmss').dump"
                        $backupPath = Join-Path $backupDir $backupName

                        Write-Host "Taking PostgreSQL backup..."

                        # pg_dump runs inside the PostgreSQL pod.
                        # This uses the PostgreSQL pod's local socket authentication.
                        $dumpCommand = "pg_dump -U '$dbUser' -d '$dbName' -Fc -f '/tmp/$backupName'"

                        kubectl exec $postgresPod `
                            -n $namespace `
                            -- sh -c $dumpCommand

                        if ($LASTEXITCODE -ne 0) {
                            throw "PostgreSQL backup failed."
                        }

                        # Copy backup from PostgreSQL pod to Jenkins workspace.
                        # Relative destination on purpose: kubectl reads "C:" in a Windows path as a pod name.
                        Set-Location $env:WORKSPACE

                        kubectl cp `
                            "$namespace/$($postgresPod):/tmp/$backupName" `
                            "backups/$backupName"

                        if ($LASTEXITCODE -ne 0) {
                            throw "Failed to copy PostgreSQL backup to Jenkins workspace."
                        }

                        Write-Host "Database backup saved: $backupPath"

                        # Remove any previous module installation Job.
                        kubectl delete job $jobName `
                            -n $namespace `
                            --ignore-not-found=true

                        if ($LASTEXITCODE -ne 0) {
                            throw "Could not remove previous module Job."
                        }

                        # Generate Kubernetes Job manifest.
                        $jobYaml = @"
apiVersion: batch/v1
kind: Job
metadata:
  name: $jobName
  namespace: $namespace
spec:
  backoffLimit: 0
  activeDeadlineSeconds: 1800
  ttlSecondsAfterFinished: 86400
  template:
    metadata:
      labels:
        app: odoo-module-install
    spec:
      restartPolicy: Never
      containers:
        - name: odoo-module-install
          image: $imageTag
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

                        # Validate generated YAML before applying.
                        if (!$jobYaml.Contains('--db_user=$(DB_USER)')) {
                            throw "DB_USER variable was not generated correctly."
                        }

                        if (!$jobYaml.Contains('--db_password=$(DB_PASSWORD)')) {
                            throw "DB_PASSWORD variable was not generated correctly."
                        }

                        $jobFile = Join-Path $env:WORKSPACE "odoo-module-job-generated.yaml"

                        # UTF-8 without BOM so kubectl parses the YAML cleanly.
                        [System.IO.File]::WriteAllText(
                            $jobFile,
                            $jobYaml,
                            (New-Object System.Text.UTF8Encoding $false)
                        )

                        Write-Host "Generated Job manifest: $jobFile"
                        Write-Host "Modules: $modules"
                        Write-Host "Action: $env:ACTION"
                        Write-Host "Image: $imageTag"

                        # Apply Kubernetes Job.
                        kubectl apply -f $jobFile

                        if ($LASTEXITCODE -ne 0) {
                            throw "Failed to create Kubernetes module installation Job."
                        }

                        # Wait for module installation to finish.
                        Write-Host "Waiting for Odoo module installation..."

                        kubectl wait `
                            --for=condition=complete `
                            "job/$jobName" `
                            -n $namespace `
                            --timeout=30m

                        $waitExitCode = $LASTEXITCODE

                        # Always retrieve logs for diagnosis.
                        kubectl logs `
                            "job/$jobName" `
                            -n $namespace `
                            --all-containers=true

                        if ($waitExitCode -ne 0) {
                            throw "Odoo module installation Job failed or timed out. Review the Job logs above."
                        }

                        Write-Host "Odoo module installation completed successfully."
                    '''
                }
            }
        }

        stage('Update Odoo Deployment') {
            steps {
                echo 'Updating Odoo Deployment with the new custom-addons image'

                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    powershell '''
                        $env:KUBECONFIG = $env:KUBECONFIG_FILE

                        $imageTag = "$env:DOCKER_IMAGE`:$env:BUILD_NUMBER"
                        $deployment = $env:K8S_DEPLOYMENT
                        $container = $env:K8S_CONTAINER
                        $namespace = $env:K8S_NAMESPACE

                        kubectl set image `
                            "deployment/$deployment" `
                            "$container=$imageTag" `
                            -n $namespace

                        if ($LASTEXITCODE -ne 0) {
                            throw "Failed to update Odoo Deployment image."
                        }

                        Write-Host "Updated image: $imageTag"
                    '''
                }
            }
        }

        stage('Deployment Verification') {
            steps {
                echo 'Verifying Odoo Kubernetes Deployment'

                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG_FILE'
                    )
                ]) {
                    powershell '''
                        $env:KUBECONFIG = $env:KUBECONFIG_FILE

                        $namespace = $env:K8S_NAMESPACE
                        $deployment = $env:K8S_DEPLOYMENT

                        # Wait for Odoo rollout.
                        kubectl rollout status `
                            "deployment/$deployment" `
                            -n $namespace `
                            --timeout=600s

                        if ($LASTEXITCODE -ne 0) {
                            throw "Odoo Deployment rollout failed."
                        }

                        # Display Deployment status.
                        kubectl get deployment $deployment -n $namespace

                        # Display Odoo pods.
                        kubectl get pods -n $namespace -o wide

                        # Display running image.
                        kubectl get deployment $deployment `
                            -n $namespace `
                            -o jsonpath='{.spec.template.spec.containers[*].image}'

                        Write-Host ""
                        Write-Host "Odoo deployment verification completed."
                    '''
                }
            }
        }
    }

    post {
        success {
            echo 'Odoo custom-addons deployment completed successfully.'
        }

        failure {
            echo 'Odoo custom-addons deployment failed. Review the failed stage and its logs.'
        }

        always {
            archiveArtifacts(
                artifacts: 'backups/*,odoo-module-job-generated.yaml',
                allowEmptyArchive: true
            )

            powershell '''
                $docker = $env:DOCKER_EXE

                if (Test-Path $docker) {
                    & $docker logout
                }
            '''

            echo 'Pipeline execution finished.'
        }
    }
}
