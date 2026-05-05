.PHONY: init plan apply destroy ssh console state-secure scan

init:
	terraform init

plan:
	terraform plan

apply:
	terraform apply
	$(MAKE) state-secure

destroy:
	terraform destroy

ssh:
	ssh rocky@$$(terraform output -raw vm_ip)

console:
	virsh console $$(terraform output -raw vm_name)

# Restrict state files so only the owner can read them
state-secure:
	@test -f terraform.tfstate && chmod 600 terraform.tfstate || true
	@test -f terraform.tfstate.backup && chmod 600 terraform.tfstate.backup || true

# Run tfsec and gitleaks if available
scan:
	@command -v tfsec  >/dev/null 2>&1 && tfsec . || echo "tfsec not installed — skipping"
	@command -v gitleaks >/dev/null 2>&1 && gitleaks detect || echo "gitleaks not installed — skipping"
