#!/bin/bash
# ============================================================================
# NFS /home 마운트 및 SSH 키 설정 스크립트
# ============================================================================
#
# 용도:
#   - 로그인 노드의 /home을 컴퓨트 노드에 NFS로 마운트
#   - 모든 사용자의 SSH 키를 자동으로 설정
#
# 사용법:
#   sudo ./setup_nfs_home_mount.sh
#
# ============================================================================

set -e  # 오류 발생 시 스크립트 중단

# 색상 정의
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 로그 함수
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# root 권한 확인
if [[ $EUID -ne 0 ]]; then
   log_error "이 스크립트는 root 권한으로 실행해야 합니다."
   echo "사용법: sudo $0"
   exit 1
fi

# 설정 변수
# 필요 시 환경변수로 오버라이드 가능:
#   NFS_SERVER=192.0.2.10 NFS_NETWORK=192.0.2.0/24 sudo ./setup_nfs_home_mount.sh
NFS_SERVER="${NFS_SERVER:-192.0.2.10}"
NFS_NETWORK="${NFS_NETWORK:-192.0.2.0/24}"
MOUNT_POINT="/home"
BACKUP_DIR="/home.local_backup"

echo "============================================================================"
echo "  NFS /home 마운트 및 SSH 키 설정"
echo "============================================================================"
echo ""
echo "이 스크립트는 다음 작업을 수행합니다:"
echo "  1. NFS 서버 설정 (로그인 노드)"
echo "  2. /home 디렉토리 NFS export"
echo "  3. 모든 사용자의 SSH 키 생성 및 설정"
echo ""
echo "현재 호스트: $(hostname)"
echo "IP 주소: $(hostname -I | awk '{print $1}')"
echo ""

# 로그인 노드인지 컴퓨트 노드인지 확인
CURRENT_IP=$(hostname -I | awk '{print $1}')
if [[ "$CURRENT_IP" == "$NFS_SERVER" ]]; then
    NODE_TYPE="master"
    log_info "로그인 노드(master)로 인식되었습니다."
else
    NODE_TYPE="compute"
    log_info "컴퓨트 노드로 인식되었습니다."
fi

echo ""
read -p "계속 진행하시겠습니까? (y/N): " -n 1 -r
echo ""
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    log_info "스크립트를 취소했습니다."
    exit 0
fi

# ============================================================================
# 로그인 노드 (Master) 설정
# ============================================================================
if [[ "$NODE_TYPE" == "master" ]]; then
    echo ""
    echo "============================================================================"
    echo "  1. NFS 서버 설정 (로그인 노드)"
    echo "============================================================================"

    # NFS 서버 패키지 확인 및 설치
    log_info "NFS 서버 패키지 확인 중..."
    if ! dpkg -l | grep -q nfs-kernel-server; then
        log_info "NFS 서버 패키지 설치 중..."
        apt-get update -qq
        apt-get install -y nfs-kernel-server
        log_success "NFS 서버 패키지 설치 완료"
    else
        log_success "NFS 서버 패키지가 이미 설치되어 있습니다."
    fi

    # /etc/exports에 /home export 추가
    log_info "/etc/exports 설정 확인 중..."
    if ! grep -q "^$MOUNT_POINT " /etc/exports 2>/dev/null; then
        log_info "/etc/exports 백업 중..."
        cp /etc/exports /etc/exports.backup.$(date +%Y%m%d_%H%M%S)

        log_info "/home을 NFS export에 추가 중..."
        echo "" >> /etc/exports
        echo "# NFS export for /home directory" >> /etc/exports
        echo "$MOUNT_POINT $NFS_NETWORK(rw,sync,no_subtree_check,no_root_squash)" >> /etc/exports
        log_success "/etc/exports 설정 완료"
    else
        log_success "/home이 이미 export 설정되어 있습니다."
    fi

    # NFS export 적용
    log_info "NFS export 적용 중..."
    exportfs -ra

    # NFS 서버 시작
    log_info "NFS 서버 시작 중..."
    systemctl enable nfs-server 2>/dev/null || true
    systemctl start nfs-server 2>/dev/null || true

    # Export 확인
    log_info "현재 NFS exports:"
    exportfs -v | grep "^$MOUNT_POINT"
    log_success "NFS 서버 설정 완료"

    echo ""
    echo "============================================================================"
    echo "  2. SSH 키 설정 (모든 사용자)"
    echo "============================================================================"

    # /home의 모든 사용자 목록
    log_info "/home의 사용자 목록 확인 중..."
    USERS=$(ls -1 $MOUNT_POINT | grep -v "lost+found" || true)
    USER_COUNT=$(echo "$USERS" | wc -l)
    log_info "총 ${USER_COUNT}명의 사용자 발견"

    # 각 사용자에 대해 SSH 키 생성 및 설정
    SUCCESS_COUNT=0
    SKIP_COUNT=0

    for USER in $USERS; do
        if [[ -z "$USER" ]]; then
            continue
        fi

        USER_HOME="$MOUNT_POINT/$USER"
        SSH_DIR="$USER_HOME/.ssh"
        PRIVKEY="$SSH_DIR/id_rsa"
        PUBKEY="$SSH_DIR/id_rsa.pub"
        AUTHKEYS="$SSH_DIR/authorized_keys"

        log_info "처리 중: $USER"

        # .ssh 디렉토리 생성
        if [[ ! -d "$SSH_DIR" ]]; then
            mkdir -p "$SSH_DIR"
            chown $USER:$USER "$SSH_DIR"
            chmod 700 "$SSH_DIR"
        fi

        # SSH 키 생성 (없는 경우)
        if [[ ! -f "$PRIVKEY" ]]; then
            log_info "  - SSH 키 생성 중..."
            sudo -u $USER ssh-keygen -t rsa -b 4096 -f "$PRIVKEY" -N "" -C "$USER@hpc-cluster" >/dev/null 2>&1
            log_success "  - SSH 키 생성 완료"
        else
            log_info "  - SSH 키가 이미 존재합니다."
        fi

        # SSH 키 권한 설정
        chown $USER:$USER "$PRIVKEY" "$PUBKEY" 2>/dev/null || true
        chmod 600 "$PRIVKEY" 2>/dev/null || true
        chmod 644 "$PUBKEY" 2>/dev/null || true

        # authorized_keys 생성 및 공개키 추가
        touch "$AUTHKEYS"
        chown $USER:$USER "$AUTHKEYS"
        chmod 600 "$AUTHKEYS"

        # 자신의 공개키가 authorized_keys에 있는지 확인
        PUBKEY_CONTENT=$(cat "$PUBKEY")
        if ! grep -qF "$PUBKEY_CONTENT" "$AUTHKEYS"; then
            log_info "  - authorized_keys에 공개키 추가 중..."
            cat "$PUBKEY" >> "$AUTHKEYS"
            log_success "  - 공개키 추가 완료"
        else
            log_info "  - 공개키가 이미 authorized_keys에 있습니다."
        fi

        SUCCESS_COUNT=$((SUCCESS_COUNT + 1))
    done

    log_success "SSH 키 설정 완료: ${SUCCESS_COUNT}/${USER_COUNT} 사용자"

    echo ""
    echo "============================================================================"
    echo "  로그인 노드 설정 완료"
    echo "============================================================================"
    echo ""
    echo "다음 단계:"
    echo "  1. 각 컴퓨트 노드에서 이 스크립트를 실행하세요:"
    echo "     scp $0 <compute_node>:/tmp/"
    echo "     ssh <compute_node> 'sudo /tmp/$(basename $0)'"
    echo ""
    echo "  2. 또는 Ansible playbook을 사용하세요:"
    echo "     ansible-playbook /opt/hpc/playbooks/33_mount_all_homes.yml"
    echo ""

# ============================================================================
# 컴퓨트 노드 설정
# ============================================================================
else
    echo ""
    echo "============================================================================"
    echo "  컴퓨트 노드 설정"
    echo "============================================================================"

    # NFS 클라이언트 패키지 확인 및 설치
    log_info "NFS 클라이언트 패키지 확인 중..."
    if ! dpkg -l | grep -q nfs-common; then
        log_info "NFS 클라이언트 패키지 설치 중..."
        apt-get update -qq
        apt-get install -y nfs-common
        log_success "NFS 클라이언트 패키지 설치 완료"
    else
        log_success "NFS 클라이언트 패키지가 이미 설치되어 있습니다."
    fi

    # 이미 마운트되어 있는지 확인
    log_info "현재 마운트 상태 확인 중..."
    if mount | grep -q "$NFS_SERVER:$MOUNT_POINT on $MOUNT_POINT"; then
        log_warning "/home이 이미 NFS로 마운트되어 있습니다."
        mount | grep "$NFS_SERVER:$MOUNT_POINT"
        log_info "스크립트를 종료합니다."
        exit 0
    fi

    # 백업 디렉토리 확인
    if [[ -d "$BACKUP_DIR" ]]; then
        log_error "백업 디렉토리가 이미 존재합니다: $BACKUP_DIR"
        echo ""
        echo "이는 이전에 /home이 백업되었음을 의미합니다."
        echo ""
        echo "계속 진행하려면 다음 중 하나를 선택하세요:"
        echo "  1. 백업 삭제: rm -rf $BACKUP_DIR"
        echo "  2. 백업 이름 변경: mv $BACKUP_DIR ${BACKUP_DIR}.old"
        echo ""
        exit 1
    fi

    # 기존 /home 백업
    log_warning "기존 /home 디렉토리를 백업합니다: $BACKUP_DIR"
    echo ""
    read -p "정말로 /home을 백업하고 NFS로 마운트하시겠습니까? (yes/no): " -r
    if [[ ! $REPLY == "yes" ]]; then
        log_info "스크립트를 취소했습니다."
        exit 0
    fi

    log_info "/home을 $BACKUP_DIR로 이동 중..."
    mv "$MOUNT_POINT" "$BACKUP_DIR"
    log_success "백업 완료"

    # 새 마운트 포인트 생성
    log_info "새 /home 디렉토리 생성 중..."
    mkdir -p "$MOUNT_POINT"
    chmod 755 "$MOUNT_POINT"

    # /etc/fstab에 NFS 마운트 추가
    log_info "/etc/fstab 설정 확인 중..."
    if ! grep -q "$NFS_SERVER:$MOUNT_POINT" /etc/fstab 2>/dev/null; then
        log_info "/etc/fstab에 NFS 마운트 추가 중..."
        cp /etc/fstab /etc/fstab.backup.$(date +%Y%m%d_%H%M%S)
        echo "" >> /etc/fstab
        echo "# NFS mount for /home from master node" >> /etc/fstab
        echo "$NFS_SERVER:$MOUNT_POINT $MOUNT_POINT nfs rw,sync,hard,intr 0 0" >> /etc/fstab
        log_success "/etc/fstab 설정 완료"
    else
        log_success "NFS 마운트가 이미 fstab에 설정되어 있습니다."
    fi

    # NFS 마운트 실행
    log_info "NFS 마운트 실행 중..."
    mount -a

    # 마운트 확인
    if mount | grep -q "$NFS_SERVER:$MOUNT_POINT on $MOUNT_POINT"; then
        log_success "NFS 마운트 성공!"
        echo ""
        log_info "마운트 정보:"
        df -h "$MOUNT_POINT" | grep -v "^Filesystem"
        echo ""
        log_info "사용자 목록:"
        ls -1 "$MOUNT_POINT" | grep -v "lost+found" | head -10
        TOTAL_USERS=$(ls -1 "$MOUNT_POINT" | grep -v "lost+found" | wc -l)
        if [[ $TOTAL_USERS -gt 10 ]]; then
            echo "... (총 ${TOTAL_USERS}명)"
        fi
    else
        log_error "NFS 마운트 실패!"
        echo ""
        echo "문제 해결:"
        echo "  1. NFS 서버 확인: showmount -e $NFS_SERVER"
        echo "  2. 네트워크 확인: ping $NFS_SERVER"
        echo "  3. 방화벽 확인: sudo ufw status"
        exit 1
    fi

    echo ""
    echo "============================================================================"
    echo "  컴퓨트 노드 설정 완료"
    echo "============================================================================"
    echo ""
    echo "백업 위치: $BACKUP_DIR"
    echo ""
    echo "SSH 테스트:"
    echo "  ssh $(hostname)"
    echo ""
    echo "특정 사용자의 로컬 데이터 복원:"
    echo "  cp -r $BACKUP_DIR/<username>/.bashrc /home/<username>/"
    echo ""
fi

echo ""
echo "============================================================================"
echo "  모든 작업이 완료되었습니다!"
echo "============================================================================"
