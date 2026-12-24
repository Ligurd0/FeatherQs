import qs.modules.common
import QtQuick

Canvas {
    id: root
    property real amplitudeMultiplier: 0.5
    property real frequency: 6
    property color color: Appearance?.colors.colPrimary ?? "#685496"
    property real lineWidth: 4
    property real fullLength: width

    onPaint: {
        var ctx = getContext("2d");
        ctx.clearRect(0, 0, width, height);

        var amplitude = root.lineWidth * root.amplitudeMultiplier;
        var frequency = root.frequency;
        var phase = Date.now() / 400.0;
        var centerY = height / 2;

        ctx.strokeStyle = root.color;
        ctx.lineWidth = root.lineWidth;
        ctx.lineCap = "round";
        var halfStroke = ctx.lineWidth / 2;
        var endX = root.width - halfStroke;
        ctx.beginPath();
        var first = true;
        var lastX = halfStroke;
        for (var x = halfStroke; x <= endX; x += 2) {
            var waveY = centerY + amplitude * Math.sin(frequency * 2 * Math.PI * x / root.fullLength + phase);
            if (first) {
                ctx.moveTo(x, waveY);
                first = false;
            } else {
                ctx.lineTo(x, waveY);
            }
            lastX = x;
        }
        if (lastX < endX && !first) {
            var endY = centerY + amplitude * Math.sin(frequency * 2 * Math.PI * endX / root.fullLength + phase);
            ctx.lineTo(endX, endY);
        }
        ctx.stroke();
    }
}
