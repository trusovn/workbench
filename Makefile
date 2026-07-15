.DEFAULT_GOAL := help

.PHONY: help doctor profiles manager skills-plan skills-apply verify

help:
	@echo "Local AI Workbench"
	@echo ""
	@echo "  make doctor                         Validate sources, profiles, and Git boundaries"
	@echo "  make profiles                       List profiles and the complete skill catalog"
	@echo "  make manager                        Start the local web manager"
	@echo "  make skills-plan PROJECT=<path>     Print installer commands without running them"
	@echo "  make skills-apply PROJECT=<path>    Install or refresh selected project skills"
	@echo "  make verify                         Run network-free workbench verification"

doctor:
	@./bin/work doctor

profiles:
	@./bin/work profiles

manager:
	@./bin/work manager

skills-plan:
	@./bin/work skills plan "$(PROJECT)"

skills-apply:
	@./bin/work skills apply "$(PROJECT)"

verify:
	@./scripts/verify
