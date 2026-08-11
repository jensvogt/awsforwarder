function Component() {}

Component.prototype.createOperations = function()
{
    component.createOperations();

    if (systemInfo.productType === "windows") {

        var targetDir = installer.value("TargetDir");
        var targetExe = targetDir + "/awsforwarder.exe";

        // Ship the config as awsforwarder.json.default (see build-release.yml) and only
        // seed awsforwarder.json from it when it isn't already present, so an existing
        // (possibly user-edited) config survives reinstalls/upgrades.
        if (!installer.fileExists(targetDir + "/awsforwarder.json")) {
            component.addOperation(
                "Copy",
                targetDir + "/awsforwarder.json.default",
                targetDir + "/awsforwarder.json"
            );
        }

        var startMenuDir =
            installer.value("StartMenuDir") + "/AwsForwarder";

        component.addOperation(
            "CreateShortcut",
            targetExe,
            startMenuDir + "/awsforwarder.lnk",
            "workingDirectory=" + installer.value("TargetDir"),
            "iconPath=" + targetExe,
            "description=AwsForwarder"
        );

        component.addOperation(
            "CreateShortcut",
            installer.value("TargetDir") + "/awsforwarder.exe",
            installer.value("DesktopDir") + "/awsforwarder.lnk",
            "workingDirectory=" + installer.value("TargetDir")
        );
    }
};