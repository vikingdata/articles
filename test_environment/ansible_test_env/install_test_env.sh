
cd
rm -rvf install_testenv
mkdir -p install_testenv
cd install_testenv

cur=`pwd`

echo "

---
- name: Sparse clone specific GitHub directory
  hosts: localhost
  connection: local
  tasks:
    - name: Initialize repo and sparse-checkout for ansible_test_env
      ansible.builtin.shell: |
        git clone --filter=blob:none --no-checkout https://github.com $cur
        cd $cur
        git sparse-checkout init --cone
        git sparse-checkout set test_environment/ansible_test_env
        git checkout main
      args:
        creates: $cur/articles/test_environment/ansible_test_env

" > clone_ansible_testenv.yml

ansible-playbook clone_ansible_testenv.yml
