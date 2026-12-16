# Claude Code with NVIDIA Nemotron (student copy)

Needs Claude Code 2.1.321 or later, Git, and an API key from https://build.nvidia.com.
Mac also needs Python 3.

Fork of https://gitlab.com/ertiz/nvidia-claude-code-agent (MIT). Changes: asks only for
your API key, uses Nemotron for every role, tests the key first, and fixes two installer bugs.
Not an official Anthropic or NVIDIA project. Anthropic does not support non-Claude models.

## Mac

    git clone https://github.com/Guru-raghav3245/nvidia-claude-code-agent-students.git && cd nvidia-claude-code-agent-students && ./install.sh

## Windows (PowerShell)

    git clone https://github.com/Guru-raghav3245/nvidia-claude-code-agent-students.git; cd nvidia-claude-code-agent-students; powershell -ExecutionPolicy Bypass -File .\install.ps1

Then open a new terminal, go to your project folder and run `claude-nvidia`.
