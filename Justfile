# Configure Vim/Neovim without installing packages (the role's simple action).
vim-config:
    ./nrun.py -r vim -a simple

# Check an Ansible JSON callback report; failures/unreachable hosts return 1.
ansible-report report:
    python3 ansible_task_view.py {{quote(report)}}

# Summarize Vim/Neovim --startuptime output, slowest sourced scripts first.
vim-startup report:
    python3 show-clock.py {{quote(report)}}
