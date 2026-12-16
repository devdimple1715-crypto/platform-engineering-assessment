terraform {
  required_version = ">= 1.6.0"

  required_providers {
    newrelic = {
      source  = "newrelic/newrelic"
      version = ">= 3.50.0, < 4.0.0"
    }
  }
}

# API key comes from NEW_RELIC_API_KEY (User key) in the environment - never a variable/file.
provider "newrelic" {
  account_id = var.account_id
  region     = "EU"
}
