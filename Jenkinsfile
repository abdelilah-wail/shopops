// ShopOps CI/CD Pipeline for the ui microservice
// Runs on Jenkins EC2 (t3.small, x86_64) using LabInstanceProfile for ECR
// and a scoped ServiceAccount kubeconfig Secret file ('shopops-jenkins-kubeconfig') for EKS.

pipeline {
    agent any

    environment {
        AWS_REGION     = 'us-east-1'
        CLUSTER_NAME   = 'shopops-eks'
        RETAIL_NS      = 'retail'
        ECR_REPO_NAME  = 'retail-ui'
        IMAGE_TAG      = "${env.BUILD_NUMBER}"
    }

    options {
        timestamps()
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '10'))
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
                script {
                    env.GIT_SHORT_SHA = sh(
                        script: 'git rev-parse --short HEAD',
                        returnStdout: true
                    ).trim()
                    env.AWS_ACCOUNT_ID = sh(
                        script: "aws sts get-caller-identity --region ${env.AWS_REGION} --cli-connect-timeout 10 --cli-read-timeout 15 --query Account --output text",
                        returnStdout: true
                    ).trim()
                    env.ECR_REGISTRY = "${env.AWS_ACCOUNT_ID}.dkr.ecr.${env.AWS_REGION}.amazonaws.com"
                    env.ECR_REPO     = "${env.ECR_REGISTRY}/${env.ECR_REPO_NAME}"
                }
                echo "Building ui tag=${env.IMAGE_TAG} (git=${env.GIT_SHORT_SHA}) for ${env.ECR_REPO}"
            }
        }

        stage('Build Image') {
            steps {
                sh """
                    docker build \
                        --platform linux/amd64 \
                        --label "org.opencontainers.image.revision=${env.GIT_SHORT_SHA}" \
                        --label "org.opencontainers.image.version=${env.IMAGE_TAG}" \
                        -t "${env.ECR_REPO}:${env.IMAGE_TAG}" \
                        src/ui
                """
            }
        }

        stage('Trivy Scan') {
            environment {
                TMPDIR          = '/var/lib/jenkins/tmp'
                TRIVY_CACHE_DIR = '/var/lib/jenkins/trivy-cache'
            }
            steps {
                // Keep Trivy temp files and DB cache on the 30 GiB root disk (not 950 MiB /tmp tmpfs)
                sh """
                    mkdir -p "${env.TMPDIR}" "${env.TRIVY_CACHE_DIR}"
                """
                // Report HIGH findings without failing the build
                sh """
                    trivy image \
                        --cache-dir "${env.TRIVY_CACHE_DIR}" \
                        --severity HIGH \
                        --no-progress \
                        --exit-code 0 \
                        "${env.ECR_REPO}:${env.IMAGE_TAG}"
                """
                // Fail build on fixable CRITICAL findings (--ignore-unfixed avoids blocking on upstream OS/base CVEs without vendor patches)
                sh """
                    trivy image \
                        --cache-dir "${env.TRIVY_CACHE_DIR}" \
                        --ignorefile .trivyignore \
                        --severity CRITICAL \
                        --ignore-unfixed \
                        --no-progress \
                        --exit-code 1 \
                        "${env.ECR_REPO}:${env.IMAGE_TAG}"
                """
            }
        }

        stage('Push to ECR') {
            steps {
                sh """
                    aws ecr get-login-password --region "${env.AWS_REGION}" --cli-connect-timeout 10 --cli-read-timeout 15 \
                        | docker login --username AWS --password-stdin "${env.ECR_REGISTRY}"
                    docker push "${env.ECR_REPO}:${env.IMAGE_TAG}"
                """
            }
        }

        stage('Deploy to EKS') {
            steps {
                withCredentials([file(credentialsId: 'shopops-jenkins-kubeconfig', variable: 'KUBECONFIG')]) {
                    sh """
                        helm upgrade --install ui src/ui/chart \
                            --namespace "${env.RETAIL_NS}" \
                            -f deploy/values/ui.yaml \
                            --set "image.repository=${env.ECR_REPO}" \
                            --set "image.tag=${env.IMAGE_TAG}" \
                            --wait \
                            --timeout 5m
                    """
                }
            }
        }

        stage('Rollout Status') {
            steps {
                withCredentials([file(credentialsId: 'shopops-jenkins-kubeconfig', variable: 'KUBECONFIG')]) {
                    sh """
                        kubectl rollout status deployment/ui -n "${env.RETAIL_NS}" --timeout=5m
                    """
                }
            }
        }
    }

    post {
        always {
            sh """
                if [ -n "\${ECR_REPO:-}" ] && [ -n "\${IMAGE_TAG:-}" ]; then
                    docker rmi -f "\${ECR_REPO}:\${IMAGE_TAG}" || true
                fi
                docker image prune -f || true
                rm -rf /var/lib/jenkins/tmp/* || true
            """
        }
    }
}
