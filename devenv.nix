{ pkgs, ... }:
let
  flake = builtins.getFlake (toString ./.);
  neovim = flake.packages.${pkgs.stdenv.hostPlatform.system}.default;
in {
  packages = [ neovim ];

  # Demo entries so `:DevenvTasksRun` has something to discover in this repo.
  # Remove them if you don't need them; devenv-tasks discovers tasks/scripts
  # from whatever devenv project you have open.
  tasks."nvf:hello".exec = ''echo "hello from devenv tasks"'';

  scripts.hello.exec = ''echo "hello from devenv scripts"'';
}
