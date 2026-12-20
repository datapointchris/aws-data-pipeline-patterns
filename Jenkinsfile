// Test, plan, apply, apply the Glue tables, then push the load image, for one environment.
//
// The agent needs uv, Terraform, Docker, jq and the AWS CLI, with credentials for the target account.
// infra/<environment>.tfvars is copied from infra/terraform.tfvars.example and kept out of the
// repository, in Jenkins' credentials or the agent's workspace.

pipeline {
  agent any

  parameters {
    choice(name: 'ENVIRONMENT', choices: ['dev', 'prod'], description: 'Which environment to deploy.')
    string(name: 'STATE_BUCKET', description: 'The S3 bucket holding Terraform state for this account.')
    string(name: 'AWS_REGION', defaultValue: 'us-east-1', description: 'The region everything is deployed into.')
  }

  stages {
    stage('Test') {
      steps {
        sh 'uv sync --all-extras --dev'
        sh 'uv run pytest'
        sh 'uv run ruff check .'
      }
    }

    stage('Build') {
      steps {
        sh './lambdas/build_wait_for_drop_marker_bundle.sh'
        sh "docker build -f containers/load_gz_csv_table/Dockerfile --build-arg PYTHON_VERSION=\"\$(cat lambda_and_container_python_version)\" -t load-gz-csv-table:${env.GIT_COMMIT} ."
      }
    }

    stage('Plan') {
      steps {
        dir('infra') {
          sh """
            terraform init -input=false \
              -backend-config="bucket=${params.STATE_BUCKET}" \
              -backend-config="key=aws-data-pipeline-patterns/${params.ENVIRONMENT}.tfstate" \
              -backend-config="region=${params.AWS_REGION}"
          """
          sh "terraform plan -input=false -var-file=${params.ENVIRONMENT}.tfvars -var=image_tag=${env.GIT_COMMIT} -out=tfplan"
          sh 'terraform show -json tfplan > tfplan.json'
        }
        // The table diff prints beside the plan, so the prod approval covers both. The database and
        // bucket come from the plan, because a first deploy has no outputs to read yet.
        sh '''
          uv run apply_glue_tables.py --dry-run \
            --database "$(jq -r .planned_values.outputs.glue_database.value infra/tfplan.json)" \
            --bucket "$(jq -r .planned_values.outputs.bucket.value infra/tfplan.json)"
        '''
      }
    }

    stage('Approve') {
      when { expression { params.ENVIRONMENT == 'prod' } }
      steps {
        input message: 'Apply this plan and these table changes to prod?'
      }
    }

    stage('Apply') {
      steps {
        dir('infra') {
          sh 'terraform apply -input=false tfplan'
        }
      }
    }

    // The tables follow Terraform, which creates their database, and precede the image push, so a
    // load never meets a table without its new columns.
    stage('Apply tables') {
      steps {
        sh '''
          uv run apply_glue_tables.py \
            --database "$(jq -r .planned_values.outputs.glue_database.value infra/tfplan.json)" \
            --bucket "$(jq -r .planned_values.outputs.bucket.value infra/tfplan.json)"
        '''
      }
    }

    // Apply runs first because it creates the ECR repository on the first deploy. Until this stage
    // finishes, the new task definition names a tag that is not pushed yet, and a load started in
    // that minute fails to pull its image. Runs are scheduled, so deploy outside their window.
    stage('Push image') {
      steps {
        script {
          def repositoryUrl = sh(script: 'terraform -chdir=infra output -raw load_gz_csv_table_repository_url', returnStdout: true).trim()
          def registry = repositoryUrl.split('/')[0]
          sh "aws ecr get-login-password --region ${params.AWS_REGION} | docker login --username AWS --password-stdin ${registry}"
          sh "docker tag load-gz-csv-table:${env.GIT_COMMIT} ${repositoryUrl}:${env.GIT_COMMIT}"
          sh "docker push ${repositoryUrl}:${env.GIT_COMMIT}"
        }
      }
    }
  }
}
