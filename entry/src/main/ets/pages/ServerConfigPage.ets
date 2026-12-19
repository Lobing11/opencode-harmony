import {
  AddressIssue,
  DEFAULT_PORT,
  PasswordIssue,
  PortIssue,
  validateAddress,
  validatePassword,
  validatePortText
} from '../network/ServerAddress';

@Entry
@ComponentV2
struct ServerConfigPage {
  @Local addressText: string = '';
  @Local portText: string = `${DEFAULT_PORT}`;
  @Local passwordText: string = '';
  @Local isAddressTouched: boolean = false;
  @Local isPortTouched: boolean = false;
  @Local isPasswordTouched: boolean = false;
  @Local isCheckPressed: boolean = false;

  private addressIssue(): AddressIssue {
    return validateAddress(this.addressText);
  }

  private portIssue(): PortIssue {
    return validatePortText(this.portText);
  }

  private passwordIssue(): PasswordIssue {
    return validatePassword(this.passwordText);
  }

  private shouldShowAddressError(): boolean {
    return (this.isAddressTouched || this.isCheckPressed) && this.addressIssue() !== AddressIssue.None;
  }

  private shouldShowPortError(): boolean {
    return (this.isPortTouched || this.isCheckPressed) && this.portIssue() !== PortIssue.None;
  }

  private shouldShowPasswordError(): boolean {
    return (this.isPasswordTouched || this.isCheckPressed) && this.passwordIssue() !== PasswordIssue.None;
  }

  private isConfigValid(): boolean {
    return this.addressIssue() === AddressIssue.None &&
      this.portIssue() === PortIssue.None &&
      this.passwordIssue() === PasswordIssue.None;
  }

  private addressErrorText(): Resource {
    switch (this.addressIssue()) {
      case AddressIssue.Empty:
        return $r('app.string.error_address_empty');
      case AddressIssue.Ipv6Unsupported:
        return $r('app.string.error_address_ipv6');
      case AddressIssue.HasScheme:
        return $r('app.string.error_address_scheme');
      case AddressIssue.ContainsPort:
        return $r('app.string.error_address_has_port');
      default:
        return $r('app.string.error_address_invalid');
    }
  }

  private portErrorText(): Resource {
    switch (this.portIssue()) {
      case PortIssue.Empty:
        return $r('app.string.error_port_empty');
      case PortIssue.NotANumber:
        return $r('app.string.error_port_not_number');
      default:
        return $r('app.string.error_port_out_of_range');
    }
  }

  private checkConfig(): void {
    this.isCheckPressed = true;
    this.isAddressTouched = true;
    this.isPortTouched = true;
    this.isPasswordTouched = true;
  }

  build() {
    Scroll() {
      Column({ space: 20 }) {
        Column({ space: 6 }) {
          Text($r('app.string.server_config_title'))
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
          Text($r('app.string.server_config_subtitle'))
            .fontSize(14)
            .lineHeight(20)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Column({ space: 16 }) {
          Column({ space: 6 }) {
            Text($r('app.string.address_label'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            TextInput({ placeholder: $r('app.string.address_placeholder'), text: this.addressText })
              .width('100%')
              .height(44)
              .backgroundColor($r('app.color.input_background'))
              .borderRadius(8)
              .onChange((value: string) => {
                this.addressText = value;
                this.isAddressTouched = true;
              })
            if (this.shouldShowAddressError()) {
              Text(this.addressErrorText())
                .fontSize(12)
                .fontColor($r('app.color.error_text'))
                .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: 6 }) {
            Text($r('app.string.port_label'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            TextInput({ placeholder: $r('app.string.port_placeholder'), text: this.portText })
              .type(InputType.Number)
              .width('100%')
              .height(44)
              .backgroundColor($r('app.color.input_background'))
              .borderRadius(8)
              .onChange((value: string) => {
                this.portText = value;
                this.isPortTouched = true;
              })
            if (this.shouldShowPortError()) {
              Text(this.portErrorText())
                .fontSize(12)
                .fontColor($r('app.color.error_text'))
                .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: 6 }) {
            Text($r('app.string.password_label'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            TextInput({ placeholder: $r('app.string.password_placeholder'), text: this.passwordText })
              .type(InputType.Password)
              .showPasswordIcon(true)
              .width('100%')
              .height(44)
              .backgroundColor($r('app.color.input_background'))
              .borderRadius(8)
              .onChange((value: string) => {
                this.passwordText = value;
                this.isPasswordTouched = true;
              })
            if (this.shouldShowPasswordError()) {
              Text($r('app.string.error_password_empty'))
                .fontSize(12)
                .fontColor($r('app.color.error_text'))
                .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        Button($r('app.string.check_config_button'))
          .width('100%')
          .height(44)
          .fontSize(16)
          .onClick(() => {
            this.checkConfig();
          })

        if (this.isCheckPressed) {
          Text(this.isConfigValid() ? $r('app.string.config_valid_message') : $r('app.string.config_invalid_message'))
            .fontSize(14)
            .fontColor(this.isConfigValid() ? $r('app.color.success_text') : $r('app.color.error_text'))
            .width('100%')
            .textAlign(TextAlign.Center)
        }
      }
      .width('100%')
      .padding(16)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .backgroundColor($r('app.color.page_background'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}
