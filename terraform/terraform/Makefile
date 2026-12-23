SHELL := /bin/bash
.DEFAULT_GOAL := help
ENV ?= dev
ifeq ($(ENV),product)
override ENV := production
endif
INIT_ARGS ?=

ifeq ($(filter $(ENV),dev shared staging production),)
$(error ENV must be dev, shared, staging, or production)
endif

ifeq ($(filter $(ENV),staging production),$(ENV))
TF_ROOT := dev
else
TF_ROOT := $(ENV)
endif

.PHONY: help bootstrap-state init prepare-docker plan apply destroy output fmt fmt-check validate validate-all test tflint checkov docs clean

help:
	@echo "make bootstrap-plan ENV=dev|staging|product    Preview bootstrap changes and imports"
	@echo "make bootstrap-state ENV=dev|staging|product   Review and apply the bootstrap plan"
	@echo "make bootstrap-state       Manage state bucket, GitHub OIDC provider and Terraform CI roles"
	@echo "make bootstrap-state ENV=staging|production  Use the selected account configuration and state"
	@echo "make init ENV=dev          Initialize the selected environment state"
	@echo "make init ENV=dev INIT_ARGS=-reconfigure  Reconfigure the local backend settings"
	@echo "make plan ENV=shared       Plan the optional account-wide budget"
	@echo "make prepare-docker        Download and verify Docker CLI plugins for dev"
	@echo "make plan ENV=dev          Save a plan for the selected environment"
	@echo "make apply ENV=dev         Review and apply saved plan"
	@echo "make destroy ENV=dev       Destroy selected environment including its app roles"
	@echo "make output ENV=dev        Show outputs"
	@echo "make fmt | fmt-check | validate | validate-all | test | tflint | checkov | docs"

.PHONY: bootstrap-plan
bootstrap-plan:
	@bash ./scripts/bootstrap-state "$(ENV)" plan

bootstrap-state:
	@bash ./scripts/bootstrap-state "$(ENV)"

init:
	@bash ./scripts/init "$(ENV)" $(INIT_ARGS)

prepare-docker:
	@python3 ./scripts/prepare-docker-plugins.py

plan:
	@./scripts/plan "$(ENV)"

apply:
	@./scripts/apply "$(ENV)"

destroy:
	@./scripts/destroy "$(ENV)"

output:
	@./scripts/output "$(ENV)"

fmt:
	terraform fmt -recursive

fmt-check:
	terraform fmt -check -recursive

validate:
	terraform -chdir="$(TF_ROOT)" init -backend=false
	terraform -chdir="$(TF_ROOT)" validate

validate-all:
	@set -e; for dir in dev shared shared/bootstrap-state modules/*/; do \
	  args=(); \
	  if [[ "$$dir" != modules/* ]]; then args+=(-lockfile=readonly); fi; \
	  terraform -chdir="$$dir" init -backend=false "$${args[@]}"; \
	  terraform -chdir="$$dir" validate; \
	done

test:
	terraform -chdir=modules/vpc init -backend=false
	terraform -chdir=modules/vpc test
	terraform -chdir=shared/bootstrap-state init -backend=false -lockfile=readonly
	terraform -chdir=shared/bootstrap-state test -var-file=../../env/bootstrap.tfvars
	terraform -chdir=dev init -backend=false -lockfile=readonly
	terraform -chdir=dev test -var-file=../env/dev.tfvars

tflint:
	tflint --init --config="$(CURDIR)/.tflint.hcl"
	tflint --recursive --config="$(CURDIR)/.tflint.hcl"

checkov:
	checkov --config-file .checkov.yml -d .

docs:
	terraform-docs --config "$(CURDIR)/.terraform-docs.yml" modules/vpc

clean:
	rm -f dev/tfplan dev/.terraform/staging/tfplan dev/.terraform/production/tfplan shared/tfplan
