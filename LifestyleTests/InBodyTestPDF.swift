import CoreGraphics
import CoreText
import Foundation
import XCTest

struct InBodyTestPDF {
    struct Text {
        let text: String
        let x: CGFloat
        let y: CGFloat

        init(_ text: String, x: CGFloat, y: CGFloat) {
            self.text = text
            self.x = x
            self.y = y
        }
    }

    var reportRows: [Text] {
        var rows = [
            Text("Возраст 39", x: 337, y: 762), Text("Рост 177 см", x: 422, y: 762),
            Text("Дата 07.02.27 09:31", x: 492, y: 762),
            Text("Вес Норма", x: 61, y: 728), Text("73.45 кг", x: 61, y: 690),
            Text("Оценка InBody", x: 235, y: 729), Text("106/100", x: 235, y: 700),
            Text("История состава тела 01.01.27", x: 235, y: 669),
            Text("Вес, кг 91,7 90,3", x: 235, y: 648), Text("Мышцы, кг 36,5 36,3", x: 235, y: 607),
            Text("Ниже нормы Норма Выше нормы", x: 61, y: 492),
            Text("Вес Норма73,45 кг", x: 61, y: 473), Text("< 51 51–78 > 78", x: 61, y: 452),
            Text("Мышцы 32.14 кг", x: 61, y: 435), Text("Жир 22,4 %", x: 61, y: 397),
            Text("Вода 41,20 л", x: 61, y: 359), Text("Белок 11,8 кг", x: 61, y: 321),
            Text("Кости 3,26 кг", x: 61, y: 283),
            Text("Ниже нормы Норма Выше нормы", x: 319, y: 492),
            Text("Висцеральный жир 7", x: 319, y: 473), Text("Индекс массы тела 23,12", x: 319, y: 435),
            Text("Безжировая масса", x: 319, y: 397), Text("57,13 кг", x: 515, y: 397),
            Text("Обмен веществ 1 682 ккал", x: 319, y: 344), Text("Суточная норма калорий 2 407 ккал", x: 319, y: 322),
            Text("Идеальный вес 71,3 кг", x: 319, y: 301), Text("До идеального веса", x: 319, y: 280),
            Text("Вес −2,15 кг Жир -2.15 кг Мышцы 0 кг", x: 319, y: 263),
            Text("Содержание мышц 49,1 кг", x: 61, y: 226), Text("Содержание жира 16,32 кг", x: 319, y: 226),
        ]
        rows += segmentRows(x: 67, mass: "3,21", ratio: "111,1", y: 190, status: "Выше нормы")
        rows += segmentRows(x: 241, mass: "3,87", ratio: "112,2", y: 190)
        rows += segmentRows(x: 153, mass: "22,11", ratio: "105,0", y: 130)
        rows += segmentRows(x: 67, mass: "9,05", ratio: "98,1", y: 59)
        rows += segmentRows(x: 241, mass: "9,42", ratio: "102,9", y: 59)
        rows += segmentRows(x: 327, mass: "0,61", ratio: "91,1", y: 190)
        rows += segmentRows(x: 510, mass: "0,72", ratio: "95,2", y: 190)
        rows += segmentRows(x: 408, mass: "7,13", ratio: "132,0", y: 130)
        rows += segmentRows(x: 327, mass: "2,04", ratio: "88,4", y: 59, status: "Ниже нормы")
        rows += segmentRows(x: 510, mass: "2,26", ratio: "99,7", y: 59)
        return rows
    }

    private func segmentRows(x: CGFloat, mass: String, ratio: String, y: CGFloat, status: String? = nil) -> [Text] {
        var rows = [Text("\(mass) кг", x: x, y: y), Text("\(ratio) %", x: x, y: y - 17)]
        if let status { rows.append(Text(status, x: x, y: y - 30)) }
        return rows
    }

    func makePDF(_ rows: [Text], pages: Int = 1, password: String? = nil) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let options = password.map {
            [kCGPDFContextOwnerPassword as String: "synthetic-owner", kCGPDFContextUserPassword as String: $0] as CFDictionary
        }
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, options))
        let font = CTFontCreateWithName("ArialMT" as CFString, 9, nil)
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            // Drawing order is deliberately opposite to the visual layout of the report.
            for row in rows.reversed() {
                context.textPosition = CGPoint(x: row.x, y: row.y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: row.text, attributes: attributes)), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
