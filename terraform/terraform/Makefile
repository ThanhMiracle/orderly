SHELL := /bin/bash
.DEFAULT_GOAL := help
ENV ?= dev

ifneq ($(ENV),dev)
ifneq ($(ENV),shared)
$(error ENV must be dev or shared)
endif
endif

.PHONY: help bootstrap-state init prepare-docker plan apply destroy output fmt fmt-check validate validate-all test tflint checkov docs clean

help:
	@echo "make bootstrap-state       Create S3 state bucket (local bootstrap state)"
	@echo "make init ENV=dev          Initialize dev or shared backend"
	@echo "make prepare-docker        Download and verify Docker CLI plugins for dev"
	@echo "make plan ENV=dev          Save a plan to ENV/tfplan"
	@echo "make apply ENV=dev         Review and apply saved plan"
	@echo "make destroy ENV=dev       Destroy selected environment, not state bucket"
	@echo "make output ENV=dev        Show outputs"
	@echo "make fmt | fmt-check | validate | validate-all | test | tflint | checkov | docs"

bootstrap-state:
	@./scripts/bootstrap-state

init:
	@./scripts/init "$(ENV)"

prepare-docker:
	@python3 ./scripts/prepare-docker-plugins.py

plan:
	@./scripts/plan "$(ENV)"

apply:
	@./scripts/apply "$(ENV)"

destroy:
	@./scripts/destroy "$(ENV)"

output:
	terraform -chdir="$(ENV)" output

fmt:
	terraform fmt -recursive

fmt-check:
	terraform fmt -check -recursive

validate:
	terraform -chdir="$(ENV)" init -backend=false
	terraform -chdir="$(ENV)" validate

validate-all:
	@set -e; for dir in dev shared shared/bootstrap-state \
	  modules/vpc modules/ec2 modules/rds modules/kms modules/secrets-manager modules/security-group modules/s3 \
	  modules/alb modules/nat-gateway modules/ecr modules/elasticache; do \
	  terraform -chdir="$$dir" init -backend=false; \
	  terraform -chdir="$$dir" validate; \
	done

test:
	terraform -chdir=modules/vpc init -backend=false
	terraform -chdir=modules/vpc test

tflint:
	tflint --init --config="$(CURDIR)/.tflint.hcl"
	tflint --recursive --config="$(CURDIR)/.tflint.hcl"

checkov:
	checkov --config-file .checkov.yml -d .

docs:
	terraform-docs --config "$(CURDIR)/.terraform-docs.yml" modules/vpc

clean:
	rm -f dev/tfplan shared/tfplan
