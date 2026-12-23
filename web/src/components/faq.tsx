import { ArrowUpRight } from "lucide-react"
import type { ReactNode } from "react"

import { BrushBackdrop } from "@/components/brush-backdrop"
import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
} from "@/components/ui/accordion"
import { Button } from "@/components/ui/button"
import { API_DOCS_URL, ISSUES_URL, externalLinkProps } from "@/lib/links"

// A link inside an answer, opening on GitHub.
function AnswerLink({ href, children }: { href: string; children: ReactNode }) {
  return (
    <a
      href={href}
      {...externalLinkProps(href)}
      className="font-medium text-foreground underline underline-offset-4 hover:text-primary"
    >
      {children}
    </a>
  )
}

const questions: Array<{ question: string; answer: ReactNode }> = [
  {
    question: "Which macOS versions are supported?",
    answer: "Arlowe Audio Router requires macOS 26 or later.",
  },
  {
    question: "Do I need Raycast?",
    answer:
      "No. Arlowe Audio Router is a standalone menu bar application. Raycast provides an optional way to control it.",
  },
  {
    question: "Can I play an app's audio on multiple devices?",
    answer:
      "Yes. You can route an application to multiple output devices simultaneously, with independent volume controls.",
  },
  {
    question: "What happens when I disconnect my headphones?",
    answer:
      "Applications fall back to the default output. Your saved routing preferences are restored when the device reconnects.",
  },
  {
    question: "Why does Arlowe Audio Router need audio recording permission?",
    answer:
      "macOS requires this permission to capture and redirect application audio. Arlowe Audio Router does not save or transmit the captured audio.",
  },
  {
    question: "Can I automate Arlowe Audio Router?",
    answer: (
      <>
        Yes. Arlowe Audio Router exposes a local JSON API over a Unix socket,
        allowing scripts and other applications to control it. See the{" "}
        <AnswerLink href={API_DOCS_URL}>API documentation</AnswerLink>.
      </>
    ),
  },
  {
    question: "How can I report a bug or suggest a feature?",
    answer: (
      <>
        You can open an issue on the{" "}
        <AnswerLink href={ISSUES_URL}>
          Arlowe Audio Router GitHub repository
        </AnswerLink>
        .
      </>
    ),
  },
]

export function Faq() {
  return (
    <section
      id="faq"
      data-header-light
      className="relative z-10 bg-background text-foreground"
    >
      {/* Two columns from lg up: the intro (left) stays in view while the
          questions (right) scroll past. */}
      <BrushBackdrop />
      <div className="relative mx-auto grid max-w-6xl gap-10 px-6 py-16 sm:px-10 sm:py-24 lg:grid-cols-[2fr_3fr] lg:gap-16">
        <div className="lg:sticky lg:top-24 lg:self-start">
          <p className="text-sm font-medium text-primary">Good to know</p>
          <h2 className="mt-4 font-heading text-3xl font-semibold tracking-tight sm:text-4xl">
            Frequently Asked Questions.
          </h2>
          <p className="mt-4 text-lg text-pretty text-muted-foreground">
            A little less wondering, a little more listening. Find answers to
            the most common questions about Arlowe Audio Router.
          </p>
          <Button asChild size="lg" className="mt-8">
            <a href={ISSUES_URL} target="_blank" rel="noopener noreferrer">
              Ask a question
              <ArrowUpRight data-icon="inline-end" />
            </a>
          </Button>
        </div>

        {/* The first question starts open, like the panel tour's first item. */}
        <Accordion
          type="single"
          collapsible
          defaultValue={questions[0].question}
          className="rounded-none border-0"
        >
          {questions.map(({ question, answer }) => (
            <AccordionItem key={question} value={question}>
              <AccordionTrigger className="text-base">
                {question}
              </AccordionTrigger>
              <AccordionContent className="max-w-125 text-base text-muted-foreground">
                {answer}
              </AccordionContent>
            </AccordionItem>
          ))}
        </Accordion>
      </div>
    </section>
  )
}
