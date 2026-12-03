
pipeline {

    agent any

    parameters {

        string(
            name: 'MODULES',
            defaultValue: 'tbip_sales',
            description: 'Comma-separated module names'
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
    }

    stages {

        stage('Checkout GitHub') {
            steps {
                checkout scm
            }
        }

        stage('Validate Modules') {
            steps {
                script {

                    if (!(params.MODULES ==~
                        /[a-zA-Z0-9_]+(,[a-zA-Z0-9_]+)*/)) {

                        error('Invalid module names')
                    }

                    env.MODULE_ACTION =
                        params.ACTION == 'INSTALL' ? '-i' : '-u'

                    env.IMAGE =
                        "${DOCKER_IMAGE}:build-${BUILD_NUMBER}"
                }

                sh 'echo "Modules: ${MODULES}"'
                sh 'echo "Operation: ${MODULE_ACTION}"'
            }
        }

        stage('Build Docker Image') {
            steps {
                sh '''
                    docker build --pull \
                      -t ${IMAGE} \
                      -f Dockerfile .
                '''
            }
        }

        stage('Push Docker Hub') {
            steps {

                withCredentials([
                    usernamePassword(
                        credentialsId: 'dockerhub-credentials',
                        usernameVariable: 'DOCKER_USER',
                        passwordVariable: 'DOCKER_PASS'
                    )
                ]) {

                    sh '''
                        echo "$DOCKER_PASS" |
                        docker login \
                          -u "$DOCKER_USER" \
                          --password-stdin

                        docker push ${IMAGE}

                        docker logout
                    '''
                }
            }
        }

        stage('Backup and Module Deployment') {
            steps {

                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG'
                    )
                ]) {

                    sh '''
                        set -euo pipefail

                        echo "Checking Kubernetes resources"

                        kubectl get deployment odoo \
                          -n ${NAMESPACE}

                        kubectl get service postgres \
                          -n ${NAMESPACE}

                        echo "Creating PostgreSQL backup"

                        mkdir -p db-backup

                        kubectl exec \
                          deployment/postgres \
                          -n ${NAMESPACE} \
                          -- sh -c \
                          'pg_dump -U "$POSTGRES_USER" -d test-db' \
                          | gzip > db-backup/test-db-${BUILD_NUMBER}.sql.gz

                        test -s db-backup/test-db-${BUILD_NUMBER}.sql.gz

                        echo "Reading current Odoo replica count"

                        ORIGINAL_REPLICAS=$(kubectl get deployment odoo \
                          -n ${NAMESPACE} \
                          -o jsonpath='{.spec.replicas}')

                        ORIGINAL_REPLICAS=${ORIGINAL_REPLICAS:-1}

                        echo "Original replicas: ${ORIGINAL_REPLICAS}"

                        echo "Stopping Odoo application"

                        kubectl scale deployment/odoo \
                          -n ${NAMESPACE} \
                          --replicas=0

                        kubectl rollout status deployment/odoo \
                          -n ${NAMESPACE} \
                          --timeout=300s

                        echo "Preparing module deployment Job"

                        kubectl delete job odoo-module-deploy \
                          -n ${NAMESPACE} \
                          --ignore-not-found

                        sed \
                          -e "s|IMAGE_PLACEHOLDER|${IMAGE}|g" \
                          -e "s|__MODULE_ACTION__|${MODULE_ACTION}|g" \
                          -e "s|__MODULES__|${MODULES}|g" \
                          k8s/odoo-module-job.yaml \
                          | kubectl apply -f -

                        echo "Running Odoo module operation"

                        if ! kubectl wait \
                          --for=condition=complete \
                          job/odoo-module-deploy \
                          -n ${NAMESPACE} \
                          --timeout=1800s
                        then
                            echo "Module deployment failed"

                            kubectl logs job/odoo-module-deploy \
                              -n ${NAMESPACE} || true

                            echo "Odoo remains stopped for safe recovery"
                            exit 1
                        fi

                        kubectl logs job/odoo-module-deploy \
                          -n ${NAMESPACE}

                        echo "Updating Odoo Deployment image"

                        kubectl set image deployment/odoo \
                          odoo=${IMAGE} \
                          -n ${NAMESPACE}

                        echo "Restoring Odoo replicas"

                        kubectl scale deployment/odoo \
                          -n ${NAMESPACE} \
                          --replicas=${ORIGINAL_REPLICAS}

                        echo "Waiting for Odoo rollout"

                        kubectl rollout status deployment/odoo \
                          -n ${NAMESPACE} \
                          --timeout=600s

                        echo "Deployment completed"
                    '''
                }
            }
        }

        stage('Verify Deployment') {
            steps {

                withCredentials([
                    file(
                        credentialsId: 'kubeconfig-odoo',
                        variable: 'KUBECONFIG'
                    )
                ]) {

                    sh '''
                        echo "Checking Odoo pods"

                        kubectl get pods -n ${NAMESPACE} -o wide

                        echo "Checking Odoo deployment"

                        kubectl get deployment odoo \
                          -n ${NAMESPACE}

                        echo "Checking deployed image"

                        kubectl get deployment odoo \
                          -n ${NAMESPACE} \
                          -o jsonpath='{.spec.template.spec.containers[?(@.name=="odoo")].image}'

                        echo ""

                        echo "Checking module Job"

                        kubectl get job odoo-module-deploy \
                          -n ${NAMESPACE}
                    '''
                }
            }
        }
    }

    post {

        always {
            archiveArtifacts(
                artifacts: 'db-backup/*.sql.gz',
                allowEmptyArchive: true,
                fingerprint: true
            )
        }

        success {
            echo 'Odoo custom addons deployment successful!'
        }

        failure {
            echo 'Deployment failed. Check Jenkins console output and backup.'
        }
    }
}
