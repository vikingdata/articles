
Ansible for test environment
==============================

_**by Mark Nielsen
Original Copyright December 2026**_

NOTE: This is not meant for production. The files will be keep
locally which makes it insecure. Use this in all "test_environment" passwords created. 

1. [anisble_install](#i) : Installing ansible
2. [Install Mysql](#m)

* * *
<a name=i></a> Installing ansible
-----
```
cd
sudo apt-get update
sudo apt-get install --only-upgrade python3-pip

rm -f install_test_env.sh
wget https://raw.githubusercontent.com/vikingdata/articles/refs/heads/main/test_environment/ansible_test_env/install_test_env.sh 


```