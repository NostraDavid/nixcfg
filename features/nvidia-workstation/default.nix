_: {
  den.aspects.nvidia-workstation = {
    meta.platforms = [
      "linux"
    ];
    nixos.imports = [
      ({
        config,
        lib,
        stable,
        local,
        unstable,
        ...
      }: let
        useNvidia = lib.elem "nvidia" config.services.xserver.videoDrivers;
        drmClients = ["display-manager.service" "nvidia-persistenced.service"];
      in {
        boot = {
          kernelPackages = unstable.linuxPackages_latest;
          # Keep nvidia and nvidia_modeset early. Loading DRM here would hold
          # sysinit.target for another 4.5 s before Home Manager can start.
          kernelModules.nvidia_drm = lib.mkIf useNvidia (lib.mkForce false);
          extraModprobeConfig = ''
            options nvidia NVreg_PreserveVideoMemoryAllocations=1
          '';
        };

        # Load DRM alongside Home Manager, before either GPU client starts.
        systemd.services.nvidia-drm = lib.mkIf useNvidia {
          description = "Load NVIDIA DRM for the graphical session";
          wantedBy = drmClients;
          before = drmClients;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${stable.kmod}/bin/modprobe nvidia_drm";
          };
        };

        services = {
          xserver.videoDrivers = [
            "nvidia"
          ];
          udev.extraRules = ''
            # Nvidia GPU power management - keep GPU powered on when in use
            ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{power/control}="on"

            # Set the I/O scheduler on NVMe disks that offer mq-deadline.
            ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="nvme*", ATTR{queue/scheduler}=="*mq-deadline*", ATTR{queue/scheduler}="mq-deadline"
          '';
        };

        programs = {
          nix-ld.libraries = [
            stable.libGL
            stable.libglvnd
          ];
          firefox = {
            preferences = {
              "gfx.x11-egl.force-enabled" = true;
              "media.ffmpeg.vaapi.enabled" = true;
              "media.hardware-video-decoding.force-enabled" = true;
            };
          };
        };

        nixpkgs.config.nvidia.acceptLicense = true;

        environment = {
          sessionVariables = {
            LIBVA_DRIVER_NAME = "radeonsi";
            MOZ_DRM_DEVICE = "/dev/dri/by-path/pci-0000:79:00.0-render";
          };
          systemPackages = [
            local.espeak-ng
            stable.android-tools
            stable.cudaPackages.cudatoolkit
            stable.cudaPackages.cudnn
            stable.cudaPackages.nccl
            stable.flite
            stable.libva-utils
            stable.nvtopPackages.full
          ];
        };

        hardware.nvidia = {
          modesetting.enable = true;
          powerManagement.enable = false;
          powerManagement.finegrained = false;
          gsp.enable = false;
          open = false;
          nvidiaSettings = true;
          nvidiaPersistenced = true;
          package = config.boot.kernelPackages.nvidiaPackages.production;
        };
      })
    ];
  };
}
