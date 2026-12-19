# Planned on the pull request, applied at its merge.
include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../modules//note"
}

# env-secrets: the workflow exports GITHUB_TOKEN to the plan, the apply and the verification
# plan; get_env with no default fails the unit where it is not set. Its value goes nowhere.
locals {
  env_secret_exported = get_env("GITHUB_TOKEN") != ""
}

inputs = {
  text = "planned on the pull request, applied at its merge"
}
