common = {
  aws_region    = "ap-southeast-1"
  region_code   = "apse1"
  prefix        = "lab"
  project       = "demo"
  environment   = "shared"
  cost_center   = "lab"
  product_owner = "platform-team"
  contact_email = "dtthanh2909@gmail.com"
}

# Replace the example email before applying shared.
budget = {
  amount_usd        = 20
  alert_emails      = ["dtthanh2909@gmail.com"]
  actual_thresholds = [50, 80, 100]
}
