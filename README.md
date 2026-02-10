# hpc-server-initialize

HPC 클러스터 초기 구축/운영 자동화를 위한 Ansible 저장소이다.

이 저장소는 공개 저장소 기준으로 민감정보를 제거한 템플릿 상태이다.
실사용 전에 반드시 사용자/노드/시크릿 값을 채워야 한다.

## Start Here

- 문서 시작점: `docs/00_start_here/README.md`
- 필수 사전조건: `docs/01_setup/01_prerequisites.md`
- 반드시 채워야 할 값: `docs/01_setup/02_required_environment_values.md`
- 초기 실행 순서: `docs/01_setup/03_bootstrap_flow.md`
- 운영 절차: `docs/02_operations/01_regular_operations_flow.md`
- 보안 체크리스트: `docs/03_security/01_public_repo_security_checklist.md`
- 예외 복구 정책: `docs/90_exceptional_recovery/README.md`

## 실제 사용 전에 반드시 해야 할 일

1. `inventory/hosts.ini`에 실제 노드와 IP를 입력한다.
2. `group_vars/cluster.yml`에 실제 사용자/네트워크 값을 입력한다.
3. `group_vars/secrets.example.yml`을 복사해 `group_vars/secrets.yml`을 만들고 실제 시크릿을 넣는다.
4. 필요하면 `ansible-vault encrypt group_vars/secrets.yml`로 암호화한다.

## 구조

- `playbooks/01_user_access_and_bootstrap`
- `playbooks/02_slurm_cluster_setup`
- `playbooks/03_module_system_setup`
- `playbooks/04_home_directory_sharing`
- `playbooks/05_storage_and_applications`
- `playbooks/06_identity_and_access_consistency`
- `playbooks/07_platform_utilities`
- `playbooks/90_exceptional_recovery` (generic template only)

- `scripts/01_toolchain_builds`
- `scripts/02_module_migration`
- `scripts/03_home_and_storage_mounts`
- `scripts/04_cluster_audit_and_diagnostics`
- `scripts/90_exceptional_recovery` (generic template only)

## LLM용 안내

LLM 기반 코드 에이전트용 구조 안내는 `README_LLM.md`를 참고한다.
