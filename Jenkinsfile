// GitOps repository pipeline.
// Triggered on pushes to develop / preview / master (multibranch job).
// Validates manifests, then asks Argo CD (hub on sys-dev) to sync the cluster(s)
// mapped to the branch. Auto-sync also reconciles on its own; this makes the
// pipeline report a clear success/failure signal.
//
// Prerequisites on the Jenkins controller/agent:
//   - agent labelled 'argocd-cli' with git, kustomize or kubectl, argocd CLI
//   - Jenkins global environment variable ARGOCD_SERVER (e.g. argocd.example.com)
//   - Jenkins Secret text credential 'argocd-sync-token' (Argo CD API token)
pipeline {
    agent { label 'argocd-cli' }

    options {
        timestamps()
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '30'))
    }

    parameters {
        choice(name: 'SYNC_MODE', choices: ['sync', 'diff'], description: 'Argo CD action after validation')
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
            }
        }

        stage('Validate manifests') {
            steps {
                withCredentials([
                    file(credentialsId: 'sops-age-key', variable: 'SOPS_AGE_KEY_FILE')
                ]) {
                    sh './ci/scripts/validate.sh'
                }
            }
        }

        stage('Determine target clusters') {
            steps {
                script {
                    def branch = env.BRANCH_NAME ?: env.GIT_BRANCH?.replaceFirst('origin/', '')
                    if (!branch) {
                        branch = sh(returnStdout: true, script: 'git rev-parse --abbrev-ref HEAD').trim()
                    }
                    env.GIT_BRANCH_NAME = branch
                    switch (branch) {
                        case 'develop':
                            env.TARGET_CLUSTERS = 'sys-dev'
                            break
                        case 'preview':
                            env.TARGET_CLUSTERS = 'pdx-preview'
                            break
                        case 'master':
                            env.TARGET_CLUSTERS = 'sys-prod fra-prod pdx-prod'
                            break
                        default:
                            error("Unsupported branch '${branch}'. Use develop, preview or master.")
                    }
                    echo "Branch ${branch} -> clusters: ${env.TARGET_CLUSTERS}"
                }
            }
        }

        stage('Argo CD sync') {
            steps {
                withCredentials([
                    string(credentialsId: 'argocd-sync-token', variable: 'ARGOCD_AUTH_TOKEN')
                ]) {
                    sh '''
                        set -euo pipefail
                        : "${ARGOCD_SERVER:?Set ARGOCD_SERVER as a Jenkins global environment variable}"
                        ./ci/scripts/argocd-sync.sh "${SYNC_MODE}" ${TARGET_CLUSTERS}
                    '''
                }
            }
        }
    }

    post {
        failure {
            echo "GitOps pipeline failed for ${env.GIT_BRANCH_NAME ?: 'unknown branch'}; check Argo CD and cluster events."
        }
    }
}
