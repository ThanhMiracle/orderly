aws_region    = "ap-southeast-1"
region_code   = "apse1"
prefix        = "lab"
project       = "demo"
environment   = "shared"
cost_center   = "lab"
product_owner = "platform-team"
contact_email = "your-email@example.com"

# Replace the example email before applying shared.
budget_amount_usd        = 20
budget_alert_emails      = ["your-email@example.com"]
budget_actual_thresholds = [50, 80, 100]
