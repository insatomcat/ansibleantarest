<#--
  Keycloak's own login page (theme/keycloak.v2/login/login.ftl of 26.8),
  with one more case: the page Keycloak shows once "Forgot Password?" has
  been submitted.

  Keycloak answers that form by starting a new login for the client the
  page was opened for, account-console when the member came from the link
  under the login form of Antares-Web, and shows its login page with the
  answer above it ("If an account matches...", emailSentMessage). A member
  who has just said they forgot their password gets a Keycloak login form
  they have never seen. In that case alone, and only when antaresAppUrl is
  set, the page keeps the title of "Forgot Password?", the answer, and a
  "Back to Login" leading to Antares-Web, as on the page before
  (login-reset-password.ftl). The case is recognised by the text of the
  message, which Keycloak and msg() both take from emailSentMessage.

  Every other login (the account page, the console of the realm) gets
  Keycloak's page unchanged: everything outside the two antaresResetSent
  tests is a verbatim copy of it.

  Deployed by the playbook (roles/keycloak/tasks/theme.yml); edit it there.
-->
<#import "template.ftl" as layout>
<#import "field.ftl" as field>
<#import "buttons.ftl" as buttons>
<#import "social-providers.ftl" as identityProviders>
<#import "passkeys.ftl" as passkeys>
<#assign antaresResetSent = properties.antaresAppUrl?has_content && message?? && message.summary == msg("emailSentMessage")>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('username','password') displayInfo=realm.password && realm.registrationAllowed && !registrationDisabled??; section>
<!-- template: login.ftl -->

    <#if section = "header">
        <#if antaresResetSent>
        ${msg("emailForgotTitle")}
        <#else>
        ${msg("loginAccountTitle")}
        </#if>
    <#elseif section = "form" && antaresResetSent>
        <@buttons.actionGroup>
          <@buttons.buttonLink id="antares-back-to-login" href=properties.antaresAppUrl label="backToLogin"/>
        </@buttons.actionGroup>
    <#elseif section = "form">
        <div id="kc-form">
          <div id="kc-form-wrapper">
            <#if realm.password>
                <form id="kc-form-login" class="${properties.kcFormClass!}" onsubmit="login.disabled = true; return true;" action="${url.loginAction}" method="post" novalidate="novalidate">
                    <#if !usernameHidden??>
                        <#assign label>
                            <#if !realm.loginWithEmailAllowed>${msg("username")}<#elseif !realm.registrationEmailAsUsername>${msg("usernameOrEmail")}<#else>${msg("email")}</#if>
                        </#assign>
                        <@field.input name="username" label=label error=messagesPerField.getFirstError('username','password')
                            autofocus=true autocomplete="${(enableWebAuthnConditionalUI?has_content)?then('username webauthn', 'username')}" value=login.username!'' />
                        <@field.password name="password" label=msg("password") error="" forgotPassword=realm.resetPasswordAllowed autofocus=usernameHidden?? autocomplete="current-password">
                            <#if realm.rememberMe && !usernameHidden??>
                                <@field.checkbox name="rememberMe" label=msg("rememberMe") value=login.rememberMe?? />
                            </#if>
                        </@field.password>
                    <#else>
                        <@field.password name="password" label=msg("password") forgotPassword=realm.resetPasswordAllowed autofocus=usernameHidden?? autocomplete="current-password">
                            <#if realm.rememberMe && !usernameHidden??>
                                <@field.checkbox name="rememberMe" label=msg("rememberMe") value=login.rememberMe?? />
                            </#if>
                        </@field.password>
                    </#if>

                    <input type="hidden" id="id-hidden-input" name="credentialId" <#if auth.selectedCredential?has_content>value="${auth.selectedCredential}"</#if>/>
                    <@buttons.loginButton />
                </form>
            </#if>
            </div>
        </div>
        <@passkeys.conditionalUIData />
    <#elseif section = "socialProviders" >
        <#if realm.password && social.providers?? && social.providers?has_content>
            <@identityProviders.show social=social/>
        </#if>
    <#elseif section = "info" >
        <#if realm.password && realm.registrationAllowed && !registrationDisabled??>
            <div id="kc-registration-container">
                <div id="kc-registration">
                    <span>${msg("noAccount")} <a href="${url.registrationUrl}">${msg("doRegister")}</a></span>
                </div>
            </div>
        </#if>
    </#if>

</@layout.registrationLayout>
