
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

        // ------------------------------------------
        // 1. CHECKOUT GITHUB
        // ------------------------------------------

        stage('Checkout GitHub') {
            steps {
                checkout scm

                echo 'GitHub checkout completed'
            }
        }

        // ------------------------------------------
        // 2. VALIDATE MODULES
        // ------------------------------------------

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
                    echo "Odoo operation: ${env.MODULE_ACTION}"
                    echo "Docker image: ${env.IMAGE}"
                }
            }
        }

        // ------------------------------------------
        // 3. CHECK REQUIRED TOOLS
        // ------------------------------------------

        stage('Check Environment') {
            steps {
                sh '''#!/bin/bash
                    set -e

                    echo "Checking required tools"

                    command -v docker
                    command -v kubectl
                    command -v gzip
                    command -v sed

                    docker version
                    kubectl version --client

                    echo "Environment verification successful"
                '''
            }
        }

        // ------------------------------------------
        // 4. BUILD DOCKER IMAGE
        // ------------------------------------------

        stage('Build Docker Image') {
            steps {
                sh '''#!/bin/bash
                    set -e

                    echo "Building Odoo custom addons image"

                    docker build --pull \
                      -t "${IMAGE}" \
                      -f Dockerfile .

                    echo "Docker image build completed"
                '''
            }
        }

        // ------------------------------------------
        // 5. PUSH DOCKER HUB
        // ------------------------------------------

        stage('Push Docker Hub') {
            steps {

                withCredentials([
                    usernamePassword(
                        credentialsId: 'dockerhub-credentials',
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_PASS'
                    )
                ]) {

                    sh '''#!/bin/bash
                        set -e

                        trap 'docker logout || true' EXIT

                        echo "Logging into Docker Hub"

                        echo "$DOCKER_PASS" |
                        docker login \
                          -u "$DOCKER_USER" \
                          --password-stdin

                        echo "Pushing image: ${IMAGE}"

                        docker push "${IMAGE}"

                        echo "Docker image pushed successfully"
                    '''
                }
            }
        }

        // ------------------------------------------
        // 6. BACKUP AND MODULE DEPLOYMENT
        // ------------------------------------------

        stage('Backup and Module Deployment') {
            steps {

                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG'
                    )
                ]) {

                    sh '''#!/bin/bash
                        set -euo pipefail

                        echo "=================================="
                        echo "KUBERNETES DEPLOYMENT"
                        echo "=================================="

                        export KUBECONFIG

                        echo "Checking Kubernetes connection"

                        kubectl cluster-info

                        echo "Checking Odoo deployment"

                        kubectl get deployment odoo \
                          -n "${NAMESPACE}"

                        echo "Checking PostgreSQL"

                        kubectl get deployment postgres \
                          -n "${NAMESPACE}"

                        # --------------------------------
                        # DATABASE BACKUP
                        # --------------------------------

                        echo "Creating PostgreSQL backup"

                        mkdir -p db-backup

                        BACKUP_FILE="db-backup/${DATABASE_NAME}-${BUILD_NUMBER}.sql.gz"

                        kubectl exec \
                          deployment/postgres \
                          -n "${NAMESPACE}" \
                          -- sh -c \
                          'pg_dump -U "$POSTGRES_USER" -d test-db' \
                          | gzip > "${BACKUP_FILE}"

                        if [ ! -s "${BACKUP_FILE}" ]; then
                            echo "Database backup failed"
                            exit 1
                        fi

                        echo "Database backup completed"

                        ls -lh "${BACKUP_FILE}"

                        # --------------------------------
                        # SAVE ORIGINAL REPLICA COUNT
                        # --------------------------------

                        ORIGINAL_REPLICAS=$(kubectl get deployment odoo \
                          -n "${NAMESPACE}" \
                          -o jsonpath='{.spec.replicas}')

                        ORIGINAL_REPLICAS=${ORIGINAL_REPLICAS:-1}

                        echo "Original Odoo replicas: ${ORIGINAL_REPLICAS}"

                        # --------------------------------
                        # RESTORE FUNCTION
                        # --------------------------------

                        restore_odoo() {

                            echo "Restoring Odoo replicas"

                            kubectl scale deployment/odoo \
                              -n "${NAMESPACE}" \
                              --replicas="${ORIGINAL_REPLICAS}"

                            kubectl rollout status deployment/odoo \
                              -n "${NAMESPACE}" \
                              --timeout=600s

                            echo "Odoo replica restoration completed"
                        }

                        # Automatically restore replicas if
                        # any subsequent deployment command fails.

                        trap restore_odoo EXIT

                        # --------------------------------
                        # STOP ODOO
                        # --------------------------------

                        echo "Stopping Odoo application"

                        kubectl scale deployment/odoo \
                          -n "${NAMESPACE}" \
                          --replicas=0

                        kubectl rollout status deployment/odoo \
                          -n "${NAMESPACE}" \
                          --timeout=300s

                        echo "Odoo stopped successfully"

                        # --------------------------------
                        # REMOVE OLD JOB
                        # --------------------------------

                        echo "Removing previous deployment Job"

                        kubectl delete job odoo-module-deploy \
                          -n "${NAMESPACE}" \
                          --ignore-not-found \
                          --wait=true

                        # --------------------------------
                        # PREPARE MODULE DEPLOYMENT JOB
                        # --------------------------------

                        echo "Preparing module deployment manifest"

                        sed \
                          -e "s|IMAGE_PLACEHOLDER|${IMAGE}|g" \
                          -e "s|__MODULE_ACTION__|${MODULE_ACTION}|g" \
                          -e "s|__MODULES__|${MODULES_CSV}|g" \
                          k8s/odoo-module-job.yaml \
                          | kubectl apply -f -

                        # --------------------------------
                        # EXECUTE MODULE INSTALLATION
                        # --------------------------------

                        echo "Starting Odoo module deployment"

                        if ! kubectl wait \
                          --for=condition=complete \
                          job/odoo-module-deploy \
                          -n "${NAMESPACE}" \
                          --timeout=1800s
                        then

                            echo "Module deployment failed"

                            kubectl logs job/odoo-module-deploy \
                              -n "${NAMESPACE}" || true

                            echo "Odoo will be restored using its previous image"

                            exit 1
                        fi

                        echo "Module operation completed"

                        kubectl logs job/odoo-module-deploy \
                          -n "${NAMESPACE}"

                        # --------------------------------
                        # UPDATE ODOO IMAGE
                        # --------------------------------

                        echo "Updating Odoo Deployment image"

                        kubectl set image deployment/odoo \
                          odoo="${IMAGE}" \
                          -n "${NAMESPACE}"

                        # --------------------------------
                        # RESTORE ODOO
                        # --------------------------------

                        echo "Restoring original Odoo replica count"

                        restore_odoo

                        # Remove EXIT trap after successful restoration.

                        trap - EXIT

                        echo "Odoo deployment completed successfully"
                    '''
                }
            }
        }

        // ------------------------------------------
        // 7. VERIFY DEPLOYMENT
        // ------------------------------------------

        stage('Verify Deployment') {
            steps {

                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG'
                    )
                ]) {

                    sh '''#!/bin/bash
                        set -euo pipefail

                        echo "=================================="
                        echo "VERIFYING ODOO DEPLOYMENT"
                        echo "=================================="

                        export KUBECONFIG

                        echo "Odoo pods"

                        kubectl get pods \
                          -n "${NAMESPACE}" \
                          -o wide

                        echo "Odoo deployment"

                        kubectl get deployment odoo \
                          -n "${NAMESPACE}"

                        echo "Odoo deployed image"

                        kubectl get deployment odoo \
                          -n "${NAMESPACE}" \
                          -o jsonpath='{.spec.template.spec.containers[?(@.name=="odoo")].image}'

                        echo ""

                        echo "Module deployment Job"

                        kubectl get job odoo-module-deploy \
                          -n "${NAMESPACE}"

                        echo "Deployment verification completed"
                    '''
                }
            }
        }
    }

    // ------------------------------------------
    // POST BUILD ACTIONS
    // ------------------------------------------

    post {

        always {

            echo 'Archiving database backup'

            archiveArtifacts(
                artifacts: 'db-backup/*.sql.gz',
                allowEmptyArchive: true,
                fingerprint: true
            )
        }

        success {

            echo '''
                ==================================
                ODOO DEPLOYMENT SUCCESSFUL
                ==================================
            '''
        }

        failure {

            echo '''
                ==================================
                ODOO DEPLOYMENT FAILED
                ==================================
                Check Jenkins console output.
                Verify Kubernetes pods and logs.
                Check the archived database backup.
                ==================================
            '''
        }
    }
}
