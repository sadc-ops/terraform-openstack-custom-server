#cloud-config
preserve_hostname: false
hostname: ${hostname}
ssh_pwauth: false
users:
  - default
%{ if console_password != "" }
  # Emergency account for the OpenStack web or serial console, when ssh no longer works.
  # sudo asks for its password.
  - name: ${console_user}
    gecos: console-only emergency access
    lock_passwd: false
    passwd: "${bcrypt(console_password)}"
    shell: /bin/bash
    sudo: "ALL=(ALL) ALL"

# Written before sshd starts on first boot. ssh_pwauth already refuses passwords,
# this keeps the account off ssh whatever the image's sshd allows.
write_files:
  - path: /etc/ssh/sshd_config.d/05-console-user.conf
    owner: root:root
    permissions: "0644"
    content: |
      DenyUsers ${console_user}
%{ endif }