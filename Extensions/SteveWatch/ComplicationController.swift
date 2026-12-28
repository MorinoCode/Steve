import ClockKit
import SwiftUI

/// Complication data source for Steve's watch face complications. Shows a
/// simple "Steve" label with a sparkles icon, and supports deep-linking to
/// the Quick Ask view when tapped.
class ComplicationController: NSObject, CLKComplicationDataSource {
    func complication(
        _ complication: CLKComplication,
        dateForNextUpdateAfter date: Date
    ) -> Date? {
        return nil
    }

    func getSupportedTimeTravelDirections(
        for complication: CLKComplication,
        withHandler handler: @escaping (CLKComplicationTimeTravelDirections) -> Void
    ) {
        handler(.none)
    }

    func getCurrentTimelineEntry(
        for complication: CLKComplication,
        withHandler handler: @escaping (CLKComplicationTimelineEntry?) -> Void
    ) {
        guard let template = template(for: complication) else {
            handler(nil)
            return
        }
        let entry = CLKComplicationTimelineEntry(date: .now, complicationTemplate: template)
        handler(entry)
    }

    func getTimelineEntries(
        for complication: CLKComplication,
        after date: Date,
        limit: Int,
        withHandler handler: @escaping ([CLKComplicationTimelineEntry]?) -> Void
    ) {
        handler([])
    }

    func getPlaceholderTemplate(
        for complication: CLKComplication,
        withHandler handler: @escaping (CLKComplicationTemplate?) -> Void
    ) {
        handler(template(for: complication))
    }

    func getLocalizableSampleTemplate(
        for complication: CLKComplication,
        withHandler handler: @escaping (CLKComplicationTemplate?) -> Void
    ) {
        handler(template(for: complication))
    }

    private func template(for complication: CLKComplication) -> CLKComplicationTemplate? {
        let image = CLKImageProvider(templateImage: UIImage(systemName: "sparkles")!)
        switch complication.family {
        case .circularSmall:
            let template = CLKComplicationTemplateCircularSmallSimpleText()
            template.imageProvider = image
            template.textProvider = CLKSimpleTextProvider(text: "Steve")
            return template
        case .modularSmall:
            let template = CLKComplicationTemplateModularSmallSimpleText()
            template.imageProvider = image
            template.textProvider = CLKSimpleTextProvider(text: "Steve")
            return template
        case .utilitarianSmall:
            let template = CLKComplicationTemplateUtilitarianSmallFlat()
            template.imageProvider = image
            template.textProvider = CLKSimpleTextProvider(text: "Steve")
            return template
        case .extraSmall:
            let template = CLKComplicationTemplateExtraSmallSimpleText()
            template.imageProvider = image
            template.textProvider = CLKSimpleTextProvider(text: "Steve")
            return template
        default:
            let template = CLKComplicationTemplateModularLargeStandardBody()
            template.headerTextProvider = CLKTextProvider(format: "Steve")
            template.body1TextProvider = CLKSimpleTextProvider(text: "Ask Steve anything")
            template.imageProvider = image
            return template
        }
    }
}
