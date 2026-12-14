// Template pipeline for APPLICATION source repositories (not this repo).
// Copy to the application repo as Jenkinsfile and adjust APP_NAME, AWS_REGION,
// ECR_REGISTRY and GITOPS_REPO.
//
// Flow:
//   1. Build and test the application
//   2. Build a container image and push it to Amazon ECR
//   3. Update the image tag in this GitOps repo on the branch matching the app branch
//   4. Push the change; Argo CD auto-syncs (and can be triggered explicitly)
//
// Branch mapping:
//   develop -> develop branch -> sys-dev
//   preview -> preview branch -> pdx-preview
//   master  -> master branch  -> sys-prod, fra-prod, pdx-prod
//
// Jenkins prerequisites:
//   - agent label 'docker-ecr' with docker, git, aws CLI (or IAM role / credential)
//   - Secret text credential 'jenkins-gitops-github-token' (PAT with contents:write on GitOps repo)
//   - optional: 'argocd-sync-token' + ARGOCD_SERVER for the explicit sync stage
pipeline {
    agent { label 'docker-ecr' }

    options {
        timestamps()
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '30'))
    }

    parameters {
        booleanParam(name: 'TRIGGER_ARGOCD_SYNC', defaultValue: false, description: 'Sync and wait via Argo CD after pushing the tag')
    }

    environment {
        APP_NAME      = 'geocentric' // change per application repo
        AWS_REGION    = 'ap-southeast-2'
        ECR_REGISTRY  = 'REPLACE_AWS_ACCOUNT_ID.dkr.ecr.ap-southeast-2.amazonaws.com'
        GITOPS_REPO   = 'github.com/deepeshbarod80/enterprise-argocd-gitops.git'
        GITOPS_DIR    = '.gitops'
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
            }
        }

        stage('Validate branch') {
            steps {
                script {
                    switch (env.BRANCH_NAME) {
                        case 'develop':
                            env.GITOPS_BRANCH = 'develop'
                            env.TARGET_CLUSTERS = 'sys-dev'
                            break
                        case 'preview':
                            env.GITOPS_BRANCH = 'preview'
                            env.TARGET_CLUSTERS = 'pdx-preview'
                            break
                        case 'master':
                            env.GITOPS_BRANCH = 'master'
                            env.TARGET_CLUSTERS = 'sys-prod fra-prod pdx-prod'
                            break
                        default:
                            error("Unsupported branch '${env.BRANCH_NAME}'. Use develop, preview or master.")
                    }
                }
            }
        }

        stage('Build and test') {
            steps {
                // Replace with the application's real build/test commands, e.g. mvn verify / npm test.
                sh 'echo "Add application build and test steps here"'
            }
        }

        stage('Build and push image to ECR') {
            steps {
                sh '''
                    set -euo pipefail
                    IMAGE_TAG="$(printf '%s' "${GIT_COMMIT}" | cut -c1-12)"
                    FULL_IMAGE="${ECR_REGISTRY}/${APP_NAME}:${IMAGE_TAG}"
                    echo "Building ${FULL_IMAGE}"
                    docker build -t "${FULL_IMAGE}" .
                    # Uses the Jenkins agent IAM role (preferred) or configure AWS credentials in Jenkins.
                    aws ecr get-login-password --region "${AWS_REGION}" \
                      | docker login --username AWS --password-stdin "${ECR_REGISTRY}"
                    docker push "${FULL_IMAGE}"
                    echo "${IMAGE_TAG}" > image-tag.txt
                '''
            }
        }

        stage('Promote image tag in GitOps repo') {
            steps {
                withCredentials([
                    string(credentialsId: 'jenkins-gitops-github-token', variable: 'GITOPS_GIT_TOKEN')
                ]) {
                    sh '''
                        set -euo pipefail
                        IMAGE_TAG="$(cat image-tag.txt)"
                        rm -rf "${GITOPS_DIR}"
                        git clone --branch "${GITOPS_BRANCH}" --single-branch \
                          "https://x-access-token:${GITOPS_GIT_TOKEN}@${GITOPS_REPO}" "${GITOPS_DIR}"
                        cd "${GITOPS_DIR}"
                        ./ci/scripts/update-image-tag.sh \
                          "${APP_NAME}" "${GITOPS_BRANCH}" "${IMAGE_TAG}" \
                          "${ECR_REGISTRY}/${APP_NAME}"
                        git config user.name "jenkins-bot"
                        git config user.email "jenkins-bot@users.noreply.github.com"
                        git add "apps/${APP_NAME}/overlays"
                        git diff --cached --quiet && { echo "No tag changes"; exit 0; }
                        git commit -m "chore(${APP_NAME}): deploy ${IMAGE_TAG} to ${GITOPS_BRANCH}"
                        git push origin "HEAD:${GITOPS_BRANCH}"
                    '''
                }
            }
        }

        stage('Trigger Argo CD sync') {
            when { expression { return params.TRIGGER_ARGOCD_SYNC } }
            steps {
                withCredentials([
                    string(credentialsId: 'argocd-sync-token', variable: 'ARGOCD_AUTH_TOKEN')
                ]) {
                    sh '''
                        set -euo pipefail
                        : "${ARGOCD_SERVER:?Set ARGOCD_SERVER as a Jenkins global environment variable}"
                        "./${GITOPS_DIR}/ci/scripts/argocd-sync.sh" sync ${TARGET_CLUSTERS}
                    '''
                }
            }
        }
    }
}
