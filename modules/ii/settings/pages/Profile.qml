import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import Qt.labs.folderlistmodel
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.common.models

ContentPage {
    id: page
    forceWidth: true
    property string descriptionMode: {
        if (Config.options.profile.descriptionText === "::uptime::") return "uptime"
        return "distro"
    }
    property string hostnameInput: SystemInfo.hostname

    property int onlinePreviewLoadLimit: 3

    Timer {
        id: profileInitTimer
        interval: 290
        running: true
        repeat: false
        onTriggered: {
            Backup.refreshLatestBackup()
            if (Config.options.profile.onlinePresets) PresetsOnline.ensureFresh()
        }
    }

    FolderListModel {
        id: avatarFolderModel
        folder: Config.options.profile.avatarPath !== "" ? Qt.resolvedUrl(Config.options.profile.avatarPath) : ""
        showDirs: false
        nameFilters: ["*.png", "*.svg", "*.jpg", "*.jpeg", "*.webp"]
    }

    Process {
        id: hostnameSetProc
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                SystemInfo.refreshHostname()
            }
        }
    }

    function applyHostname() {
        const newName = page.hostnameInput.trim()
        if (newName.length === 0 || newName === SystemInfo.hostname) return
        hostnameSetProc.command = ["hostnamectl", "set-hostname", newName]
        hostnameSetProc.running = true
    }

    Connections {
        target: SystemInfo
        function onHostnameChanged() {
            hostnameField.value = Qt.binding(() => SystemInfo.hostname)
        }
    }

    ColumnLayout {
        id: mainLayout
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 20

        ContentSection {
            icon: "person"
            shape: MaterialShape.Shape.Circle
            title: Translation.tr("Avatar")

            GroupedList {
                ConfigTextArea {
                    id: avatarField
                    Layout.fillWidth: true
                    buttonIcon: "folder_open"
                    text: Translation.tr("Avatar path")
                    placeholderText: Translation.tr("Leave empty to use ~/.face, e.g. /home/youruser/Pictures/avatar")
                    value: Config.options.profile.avatarPath
                    onValueChanged: {
                        avatarDebounceTimer.restart()
                    }

                    Timer {
                        id: avatarDebounceTimer
                        interval: 1000
                        repeat: false
                        onTriggered: {
                            Config.options.profile.avatarPath = avatarField.value
                        }
                    }

                    confirmButtonVisible: Config.options.profile.avatarPath !== ""
                    confirmButtonIcon: "add"
                    onConfirmClicked: {
                        GlobalStates.settingsOpen = false
                        if (Config.options.profile.avatarPath !== "") {
                            Quickshell.execDetached(["dolphin", Config.options.profile.avatarPath])
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    readonly property bool showEmptyState: Config.options.profile.avatarPath === "" || avatarFolderModel.count === 0
                    implicitHeight: showEmptyState ? placeholderCol.implicitHeight : avatarFlow.implicitHeight

                    Flow {
                        id: avatarFlow
                        visible: !parent.showEmptyState
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        Repeater {
                            model: avatarFolderModel
                            delegate: Rectangle {
                                required property string fileName
                                required property string filePath
                                width: 64
                                height: 64
                                radius: width / 2
                                color: Appearance.colors.colLayer2

                                property bool isSelected: FileUtils.trimFileProtocol(filePath.toString()) === Config.options.profile.avatarPicture

                                Image {
                                    id: avatarImage
                                    anchors.fill: parent
                                    source: filePath
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    sourceSize.width: 128
                                    sourceSize.height: 128
                                    layer.enabled: status === Image.Ready
                                    layer.effect: OpacityMask {
                                        maskSource: Rectangle {
                                            width: 64; height: width; radius: width / 2 
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: parent.isSelected
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.rightMargin: 2
                                    anchors.bottomMargin: 2
                                    width: 20
                                    height: width
                                    radius: width / 2
                                    color: Appearance.colors.colPrimary

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "check"
                                        iconSize: Appearance.font.pixelSize.small
                                        color: Appearance.colors.colOnPrimary
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Config.options.profile.avatarPicture = FileUtils.trimFileProtocol(filePath.toString())
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        id: placeholderCol
                        visible: parent.showEmptyState
                        anchors.centerIn: parent
                        z: 1
                        spacing: 4

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignHCenter
                            text: "image"
                            iconSize: 32
                            color: Appearance.colors.colSubtext
                        }
                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            text: Config.options.profile.avatarPath === ""
                                ? Translation.tr("Pick a folder above to see avatars here")
                                : Translation.tr("No images found in folder")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                        }
                    }
                }
            }

            ContentSubsection {
                title: Translation.tr("Identity")

                GroupedList {
                    ConfigTextArea {
                        id: displayNameField
                        buttonIcon: "badge"
                        placeholderText: SystemInfo.username
                        text: Translation.tr("Display name")
                        value: Config.options.profile.displayName

                        Timer {
                            id: displayNameDebounceTimer
                            interval: 800
                            running: false
                            onTriggered: {
                                Config.options.profile.displayName = displayNameField.value
                            }
                        }
                        onValueChanged: displayNameDebounceTimer.restart()
                    }

                    ConfigTextArea {
                        id: hostnameField
                        Layout.fillWidth: true
                        buttonIcon: "dns"
                        placeholderText: SystemInfo.hostname
                        text: Translation.tr("Hostname")
                        description: Translation.tr("Requires authentication to change")
                        value: page.hostnameInput
                        onValueChanged: page.hostnameInput = value

                        confirmButtonVisible: page.hostnameInput.trim() !== "" && page.hostnameInput.trim() !== SystemInfo.hostname
                        onConfirmClicked: {
                            page.applyHostname();
                        }
                    }

                    ConfigSelectionArray {
                        text: Translation.tr("Description text")
                        icon: "subtitles"
                        currentValue: page.descriptionMode
                        onSelected: newValue => {
                            page.descriptionMode = newValue
                            if (newValue === "distro") Config.options.profile.descriptionText = "::distro::"
                            if (newValue === "uptime") Config.options.profile.descriptionText = "::uptime::"
                        }
                        options: [
                            { displayName: Translation.tr("Distro"), icon: "deployed_code", value: "distro" },
                            { displayName: Translation.tr("Uptime"), icon: "timelapse",     value: "uptime" },
                        ]
                    }
                }
            }
        }

        ContentSection {
            icon: "backup"
            shape: MaterialShape.Shape.Cookie7Sided
            title: Translation.tr("Full backup")

            GroupedList {
                RippleButton {
                    Layout.fillWidth: true
                    implicitHeight: createBackupRow.implicitHeight + 16
                    buttonRadius: Appearance.rounding.small
                    colBackground: "transparent"
                    colBackgroundHover: Appearance.colors.colLayer1Hover
                    colRipple: Appearance.colors.colLayer1Active
                    horizontalPadding: 10
                    enabled: !Backup.running
                    onClicked: Backup.createBackup()

                    contentItem: RowLayout {
                        id: createBackupRow
                        spacing: 12

                        MaterialSymbol {
                            text: Backup.running ? "hourglass_top" : "archive"
                            iconSize: Appearance.font.pixelSize.huge
                            color: Backup.running ? Appearance.colors.colSubtext : Appearance.colors.colPrimary
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            StyledText {
                                Layout.fillWidth: true
                                text: Backup.running ? Translation.tr("Creating backup…") : Translation.tr("Create full backup")
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.normal
                            }
                            StyledText {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: Translation.tr("Archives Hyprland, FeatherQs, shell configs, themes, wallpapers, avatar, assets, and an auto-restore script into a single ZIP")
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                        }

                        MaterialSymbol {
                            text: "chevron_right"
                            iconSize: Appearance.font.pixelSize.larger
                            color: Appearance.colors.colSubtext
                        }
                    }
                }

                RippleButton {
                    Layout.fillWidth: true
                    implicitHeight: openBackupRow.implicitHeight + 16
                    buttonRadius: Appearance.rounding.small
                    colBackground: "transparent"
                    colBackgroundHover: Appearance.colors.colLayer1Hover
                    colRipple: Appearance.colors.colLayer1Active
                    horizontalPadding: 10
                    onClicked: Backup.openBackupFolder()

                    contentItem: RowLayout {
                        id: openBackupRow
                        spacing: 12

                        MaterialSymbol {
                            text: "folder_open"
                            iconSize: Appearance.font.pixelSize.huge
                            color: Appearance.colors.colOnLayer1
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            StyledText {
                                Layout.fillWidth: true
                                text: Translation.tr("Open backups folder")
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.normal
                            }
                            StyledText {
                                Layout.fillWidth: true
                                elide: Text.ElideMiddle
                                text: Backup.backupDir
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                        }

                        MaterialSymbol {
                            text: "open_in_new"
                            iconSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colSubtext
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    visible: Backup.lastZipName !== "" || Backup.lastError !== ""
                    implicitHeight: statusRow.implicitHeight + 12

                    RowLayout {
                        id: statusRow
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                        }
                        spacing: 10

                        MaterialSymbol {
                            text: Backup.lastError !== "" ? "error" : "check_circle"
                            iconSize: Appearance.font.pixelSize.larger
                            color: Backup.lastError !== "" ? Appearance.colors.colError : Appearance.colors.colPrimary
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            StyledText {
                                Layout.fillWidth: true
                                elide: Text.ElideMiddle
                                wrapMode: Backup.lastError !== "" ? Text.Wrap : Text.NoWrap
                                text: Backup.lastError !== "" ? Backup.lastError : Backup.lastZipName
                                color: Backup.lastError !== "" ? Appearance.colors.colError : Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.small
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: Backup.lastError === "" && Backup.lastZipName !== ""
                                text: Translation.tr("%1 • %2 files")
                                    .arg(Backup.formatBytes(Backup.lastSizeBytes))
                                    .arg(Backup.lastFileCount)
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                        }

                        RippleButton {
                            visible: Backup.lastError === "" && Backup.lastZipPath !== ""
                            implicitWidth: copyFileRow.implicitWidth + 20
                            implicitHeight: 32
                            buttonRadius: Appearance.rounding.full
                            colBackground: Appearance.colors.colSecondaryContainer
                            colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                            colRipple: Appearance.colors.colSecondaryContainerActive
                            onClicked: Backup.copyBackupFile()
                            altAction: () => Backup.copyRestoreCommand()

                            StyledToolTip {
                                text: Translation.tr("Left-click: copy ZIP file\nRight-click: copy restore command")
                            }

                            contentItem: RowLayout {
                                id: copyFileRow
                                spacing: 6

                                MaterialSymbol {
                                    text: "content_copy"
                                    iconSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colOnSecondaryContainer
                                }

                                StyledText {
                                    text: Translation.tr("Copy file")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colOnSecondaryContainer
                                }
                            }
                        }
                    }
                }
            }
        }

        ContentSection {
            icon: "wall_art"
            shape: MaterialShape.Shape.Pentagon
            title: Translation.tr("Presets")
            contentPage: page
            estimatedHeight: 340
            contentComponent: Component {
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

            GroupedList {
                ConfigTextArea {
                    id: presetNameField
                    Layout.fillWidth: true
                    fieldWidth: 300
                    buttonIcon: "newsmode"
                    text: Translation.tr("Save as")
                    placeholderText: Translation.tr("Name, description (optional)")

                    confirmButtonVisible: presetNameField.value.trim() !== ""
                    confirmButtonIcon: "save"
                    onConfirmClicked: {
                        Presets.save(presetNameField.value)
                        presetNameField.value = ""
                    }
                }

                RippleButton {
                    Layout.fillWidth: true
                    implicitHeight: 42
                    buttonRadius: Appearance.rounding.small
                    colBackground: "transparent"
                    colBackgroundHover: "transparent"
                    colRipple: Appearance.colors.colLayer1Active
                    horizontalPadding: 8
                    onClicked: Presets.pickImportZip()
                    contentItem: RowLayout {
                        spacing: 10
                        MaterialSymbol {
                            text: "upload"
                            iconSize: Appearance.font.pixelSize.larger
                            color: Appearance.colors.colOnLayer1
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: Translation.tr("Import ZIP")
                            color: Appearance.colors.colOnLayer1
                        }
                        MaterialSymbol {
                            text: "chevron_right"
                            iconSize: Appearance.font.pixelSize.larger
                            color: Appearance.colors.colSubtext
                        }
                    }
                }

                ConfigSwitch {
                    buttonIcon: "cloud_download"
                    text: Translation.tr("Show online presets")
                    checked: Config.options.profile.onlinePresets
                    onCheckedChanged: {
                        Config.options.profile.onlinePresets = checked
                        if (checked) PresetsOnline.ensureFresh()
                    }
                }
            }

            StyledText {
                Layout.fillWidth: true
                Layout.topMargin: 40
                visible: Presets.folderModel.count === 0
                horizontalAlignment: Text.AlignHCenter
                text: Translation.tr("No presets yet")
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.normal
            }

            Flow {
                Layout.topMargin: 10
                Layout.fillWidth: true
                width: parent.width
                spacing: 12
                visible: Presets.folderModel.count > 0

                Repeater {
                    model: Presets.folderModel
                    delegate: PresetsCard {
                        id: presetDelegate
                        required property string fileName
                        required property string filePath
                        readonly property real cardWidth: parent.width >= 480 ? Math.floor((parent.width - parent.spacing) / 2) : parent.width
                        implicitWidth: cardWidth
                        width: cardWidth

                        property string presetName: fileName.replace(".json", "")
                        property string presetWallpaper: ""
                        property string presetDescription: ""

                        FileView {
                            path: presetDelegate.filePath
                            onLoaded: {
                                try {
                                    const data = JSON.parse(text())
                                    presetDelegate.presetWallpaper = Presets.previewImage(data)
                                    presetDelegate.presetDescription = data?._presetMeta?.description ?? ""
                                } catch (e) {
                                    console.log("Failed to parse preset:", e)
                                }
                            }
                        }

                        imageSource: presetDelegate.presetWallpaper
                        title: presetDelegate.presetName
                        description: presetDelegate.presetDescription !== "" ? presetDelegate.presetDescription : Translation.tr("Saved preset")
                        onApply: () => Presets.apply(presetDelegate.presetName)
                        onRemove: () => Presets.remove(presetDelegate.presetName)
                        onOverwrite: () => Presets.overwrite(presetDelegate.presetName)
                        onExportZip: () => Presets.exportZip(presetDelegate.presetName)
                    }
                }
            }

            ContentSubsection {
                title: Translation.tr("Downloaded")
                visible: Presets.onlineFolderModel.count > 0

                Flow {
                    Layout.fillWidth: true
                    width: parent.width
                    spacing: 12

                    Repeater {
                        model: Presets.onlineFolderModel
                        delegate: PresetsCard {
                            id: onlineDelegate
                            required property string fileName
                            required property string filePath
                            readonly property real cardWidth: parent.width >= 480 ? Math.floor((parent.width - parent.spacing) / 2) : parent.width
                            implicitWidth: cardWidth
                            width: cardWidth

                            property string presetName: fileName.replace(".json", "")
                            property string presetWallpaper: ""
                            property string presetDescription: ""

                            FileView {
                                path: onlineDelegate.filePath
                                onLoaded: {
                                    try {
                                        const data = JSON.parse(text())
                                        onlineDelegate.presetWallpaper = Presets.previewImage(data)
                                        onlineDelegate.presetDescription = data?._presetMeta?.description ?? ""
                                    } catch (e) {
                                        console.log("Failed to parse online preset:", e)
                                    }
                                }
                            }

                            imageSource: onlineDelegate.presetWallpaper
                            title: onlineDelegate.presetName
                            description: onlineDelegate.presetDescription !== "" ? onlineDelegate.presetDescription : Translation.tr("Downloaded preset")
                            onApply: () => Presets.applyOnline(onlineDelegate.presetName)
                            onRemove: () => Presets.removeOnline(onlineDelegate.presetName)
                            onOverwrite: () => Presets.overwrite(onlineDelegate.presetName)
                            onExportZip: () => Presets.exportZip(onlineDelegate.presetName)
                        }
                    }
                }
            }
                }
            }
        }

        ContentSection {
            icon: "upload"
            shape: MaterialShape.Shape.Slanted
            title: Translation.tr("Imported")
            visible: Presets.importedFolderModel.count > 0
            contentPage: page
            estimatedHeight: 240
            contentComponent: Component {
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

            Flow {
                Layout.fillWidth: true
                width: parent.width
                spacing: 12

                Repeater {
                    model: Presets.importedFolderModel
                    delegate: PresetsCard {
                        id: importedDelegate
                        required property string fileName
                        required property string filePath
                        readonly property real cardWidth: parent.width >= 480 ? Math.floor((parent.width - parent.spacing) / 2) : parent.width
                        implicitWidth: cardWidth
                        width: cardWidth

                        property string presetName: fileName.replace(".json", "")
                        property string presetWallpaper: ""
                        property string presetDescription: ""

                        FileView {
                            path: importedDelegate.filePath
                            onLoaded: {
                                try {
                                    const data = JSON.parse(text())
                                    importedDelegate.presetWallpaper = Presets.previewImage(data)
                                    importedDelegate.presetDescription = data?._presetMeta?.description ?? ""
                                } catch (e) {
                                    console.log("Failed to parse imported preset:", e)
                                }
                            }
                        }

                        imageSource: importedDelegate.presetWallpaper
                        title: importedDelegate.presetName
                        description: importedDelegate.presetDescription !== "" ? importedDelegate.presetDescription : Translation.tr("Imported preset")
                        onApply: () => Presets.applyImported(importedDelegate.presetName)
                        onRemove: () => Presets.removeImported(importedDelegate.presetName)
                        onOverwrite: () => Presets.overwrite(importedDelegate.presetName)
                        onExportZip: () => Presets.exportZip(importedDelegate.presetName)
                    }
                }
            }
                }
            }
        }

        ContentSection {
            icon: "link_2"
            shape: MaterialShape.Shape.Bun
            title: Translation.tr("Browse Online")
            visible: Config.options.profile.onlinePresets
            contentPage: page
            estimatedHeight: 420
            contentComponent: Component {

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 10

                GroupedList {
                    RippleButton {
                        id: refreshOnlineBtn
                        Layout.fillWidth: true
                        Layout.bottomMargin: 6
                        implicitHeight: refreshContentItem.implicitHeight + 8
                        colBackgroundHover: Appearance.colors.colLayer1Hover
                        onClicked: PresetsOnline.refresh()

                        contentItem: RowLayout {
                            id: refreshContentItem
                            spacing: 10

                            OptionalMaterialSymbol {
                                icon: "cloud_download"
                                iconSize: Appearance.font.pixelSize.larger
                            }

                            StyledText {
                                Layout.fillWidth: true
                                text: "blapples.github.io"
                                color: Appearance.colors.colOnSecondaryContainer
                            }

                            MaterialSymbol {
                                text: "refresh"
                                iconSize: Appearance.font.pixelSize.normal
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 6

                        MaterialSymbol {
                            text: PresetsOnline.error !== "" ? "error" : "wallpaper"
                            iconSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colSubtext
                        }

                        StyledText {
                            horizontalAlignment: Text.AlignHCenter
                            text: PresetsOnline.error !== ""
                                ? PresetsOnline.error
                                : PresetsOnline.loading
                                    ? Translation.tr("Loading…")
                                    : (PresetsOnline.pending.length + " " + Translation.tr("presets available"))
                            color: Appearance.colors.colSubtext
                            font.pixelSize: Appearance.font.pixelSize.smaller
                        }
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    width: parent.width
                    spacing: 8
                    visible: PresetsOnline.pending.length > 0

                    Repeater {
                        model: PresetsOnline.pending
                        delegate: Rectangle {
                            id: onlineCard
                            required property var modelData
                            required property int index
                            readonly property bool busy: PresetsOnline.downloadingName === modelData.name
                            readonly property real cardWidth: parent.width >= 480 ? Math.floor((parent.width - parent.spacing) / 2) : parent.width
                            implicitWidth: cardWidth
                            width: cardWidth
                            implicitHeight: 186
                            radius: Appearance.rounding.normal
                            color: Appearance.colors.colLayer1

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                Rectangle {
                                    id: onlineImageRect
                                    Layout.fillWidth: true
                                    implicitHeight: 130
                                    radius: Appearance.rounding.normal
                                    color: Appearance.colors.colLayer2

                                    StyledImage {
                                        property bool finished: false
                                        anchors.fill: parent
                                        fillMode: Image.PreserveAspectCrop
                                        source: {
                                            const local = PresetsOnline.thumbFor(onlineCard.modelData)
                                            if (local !== "") return local
                                            return onlineCard.index < page.onlinePreviewLoadLimit ? onlineCard.modelData.screenshot : ""
                                        }
                                        cache: true
                                        antialiasing: true
                                        sourceSize.width: onlineImageRect.width * 2
                                        sourceSize.height: onlineImageRect.height * 2
                                        onStatusChanged: {
                                            if (status === Image.Error) {
                                                console.log("[onlineCard] failed to load image:", onlineCard.modelData.name, source)
                                            }
                                            if (!finished && (status === Image.Ready || status === Image.Error)) {
                                                finished = true
                                                page.onlinePreviewLoadLimit += 1
                                            }
                                        }
                                        layer.enabled: status === Image.Ready
                                        layer.effect: OpacityMask {
                                            maskSource: Item {
                                                width: onlineImageRect.width
                                                height: onlineImageRect.height
                                                Rectangle {
                                                    anchors.fill: parent
                                                    radius: onlineImageRect.radius
                                                }
                                                Rectangle {
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.bottom: parent.bottom
                                                    height: onlineImageRect.radius
                                                }
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.margins: 10
                                    spacing: 8

                                    StyledText {
                                        Layout.fillWidth: true
                                        text: onlineCard.modelData.title
                                        elide: Text.ElideRight
                                        color: Appearance.colors.colOnLayer1
                                    }

                                    RippleButton {
                                        implicitWidth: 32; implicitHeight: 32
                                        buttonRadius: Appearance.rounding.full
                                        enabled: !onlineCard.busy
                                        colBackground: Appearance.colors.colPrimary
                                        colBackgroundHover: Appearance.colors.colPrimaryHover
                                        colRipple: Appearance.colors.colPrimaryActive
                                        downAction: () => PresetsOnline.download(onlineCard.modelData)

                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: onlineCard.busy ? "hourglass_top" : "download"
                                            iconSize: Appearance.font.pixelSize.normal
                                            color: Appearance.colors.colOnPrimary
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            }
        }
    }
}