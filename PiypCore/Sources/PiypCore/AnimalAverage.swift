import Foundation

/// What all cats have in common, and all dogs.
///
/// Two prints of any cats are close, because they both show a cat. Once this common part is removed, what is left is
/// what makes each of them different. These are the average prints of 68 cats and 90 dogs of public datasets
/// (Cat Individual Images and DogFaceNet), made by revision 2 of `GenerateImageFeaturePrintRequest`. The average of
/// the photos of the person would not do: most of them show the same animal, whose own features would go away.
struct AnimalAverage {
    /// Of length 1.
    let direction: [Float]
    /// How much of a print of length 1 is common.
    let weight: Float

    static func of(_ kind: AnimalSighting.Kind) -> AnimalAverage {
        switch kind {
        case .cat: cat
        case .dog: dog
        }
    }

    private init(weight: Float, base64: String) {
        let values = Data(base64Encoded: base64, options: .ignoreUnknownCharacters)!.map { Float(Int8(bitPattern: $0)) }
        let length = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        direction = values.map { $0 / length }
        self.weight = weight
    }

    private static let cat = AnimalAverage(
        weight: 0.842,
        base64: """
            /v0BBwMW/AP/AQIBAf4GAP0B/gD7/fv9AQUJgQL7AwT7AvoDAgn8/Pj+/gf+9QMMAAP6BfH4Bvz///0CFgUJBv39APn+Cfv8+vYD/gMCBvb6/g
            L79gAIAQABAgj8/QL6/fkABgABAQ38Afz/A/IICf/9Dv/xAgP2+gMB+gYA/P8C7QP8BAD0/v8HAff9/vsABP0C+/MC+wYF+QL/Av4D+AQHAvv5
            /fn+C/n7/f4EAAT7AAj6//0G/xH2Af8F+QEEAgL69QL9BPr6AQcFBgP3BwD8+wD1/AH//wb/BP7/+QEVBQT8+QIG//MB/wL1/f35AfoD+vwH/v
            r9AwT+AAb7B/cD9v0WBv/8BAEF/gAD+wT6CAAE/QAI/AkA+/8HFf8D+AkD7AMG9vsD/gIDA/n5/fr47Aj6CwEG//X9+f8D9/33AvwH9f///v76
            AgIA/wQE/fYG//z5AgEJ/v0FA/n+Av8C/v/+AwP2/wcC/gQGBv0B/AD+B/j86gAO/wf2BAD9/fwD+f8M/f4ECwEXAAMF6QL//wADAgYA/gL//g
            D6//wA/f/5AgIC/gMFBwH5AAP///wBAwT++wD6+AMLAAME8wAF/QIL/f8H//YJ/fv/BgYB/QL8BQX+/wAD+wQAAwQODPwE5f38/f8CAv4ABgID
            B/799gH8AQED/QID/Abz/wAEBAP+/wH4AgcB//AA/fX9Af8ABPsABPj9+f3+BAD/DvoEBQMGCwL6DfoE/wEPAPj89QH9+Bf69A4CDfsEAAb9/w
            EB/P/7/wED/Af3+wIGBfr79gYBBAH4/Qv9BfoB/Qf4/gX//v77Bwj99wELAv79Cv7/9wgO9AAFAPL9EwMBAgMG/AP9+wAA+P4CAxAD/P/9AR8E
            BQP1AvwD/QcCBgIEBwP/BwQC/RMN/Qb9AwIB/wYFAQQG+wMFAAMC9ff/+wUA/AYHAPQCBAUDCQT9+QUF9/oBAgf+C/0B+foDBv4A/AL9CQIC/Q
            EQAQT5+Pv7Bv4DAwX5AAH/Agj//P0FCv8C
            """)

    private static let dog = AnimalAverage(
        weight: 0.797,
        base64: """
            /AHrBgYa//oA/fkDAPcEBP0C/fsE/voDAgIFgfv7BAf/B/wC+gf99wn3+BIB+f4MAwb4A+j5AvgIBgL9Hv/+A/7+/AD/Avv8+fT+/AYAA/QCB/
            f88QIDBAAH/wb8/gID/f74C/wCAQj/B/j+/vQJAAL+BgXmAAP4AwQA/AcE/AME/AACCgLyA/wA/vP/+vf8BfcE/OoB+goQ+v/1BgH6AgEDAf8C
            //r/Cvj+/voCAQT1+xD/Af33AA/4BfoB/wUBBQX++gEAAvkA/wIBBwb6Bf0C/Pr6AgH9/wUCAe36+f0h/gEC9wT/Af8G+wj8+fn7AP79/fz/AA
            kF/AAC+gTsCgL8AQIW/gP0CPsCBQMB/AD5BQYC9AsDAwwF/QICFv78/QgB7xH98v39BAT6+gD++gEC7AICAgQBAvb6/wMNAf77APcE9QID/AP9
            AQj///4E+fcF/vgDCgEK+/8HAwAC/fwC+vkHB/7vCQkC//7/AAAE/v74AgL58AUL+wP2/QAE+v4F/AAO+/0ID/kSAQkB8QAA/f79CwcA+////Q
            T6//0D/fr6CwL8//38Av8BA/4H/AIBB/4B9AD5AvwXAAIA/P0F+wAD+gAL/vn7BAMC/wcHAPH8Bf0DCgIA/QT7/QEGC/YD9/4EAP4G//kCBv4E
            Bfv6AAD/BPcL//z09gbx/Af9Avz//P/9/AsFAvEBBgL/AQEA/gb+CP33/voEAAMBCfr+BP0HBP/8APz9Bv8ZBvr+/v4A/w363hEDEvcDA/3/Af
            8EA///+AsKAgT5+gH/Av76/QEAAAH+/wn/BPgA+gP5AgIDAPz+CQr+8QUGBwECAP4C/QcD+AAD//f8DQL///oC9QUC//0A+P4A/w8F/AL9+RkB
            BP/7AgYBAAYDAAIIBQL9Bf7+/PwA/AH+B//+/v76Bgn++AkFAQgEAPD6/AEA/BEGAvH9BAT/Bf72+wMDAvn+BwUGGPwD+gYCA/0C+gMC/wH9//
            4MCw4A/PzxB/cC/gT5BQX/AgD+Af76D///
            """)
}
