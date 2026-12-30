// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//  questions.js
//
//  The question bank. Seal/Swap/SwapQuestions.swift holds the same list, and
//  tools/webtests/swap.test.mjs fails if they differ.

export const GROUPS = Object.freeze([
  ["Us", [
    "What did you really think of me when we first met?",
    "What is the dumbest thing we have ever done together?",
    "When did you know we would be close?",
    "What is the best day we have had together?",
    "What is something I did that you still think about?",
    "What do you brag about me to other people?",
    "What would you miss about me first?",
    "What do we never talk about but should?",
    "What is our best inside joke, and can you still explain it?",
    "Which photo of us would you save, and why?",
    "What did you almost text me and then delete?",
    "What are we going to laugh about in ten years?",
  ]],
  ["Spicy", [
    "What do I do that annoys you the most?",
    "What is the biggest lie you ever told me?",
    "What do people say about me when I am not there?",
    "When were you the most mad at me and never said so?",
    "What are you jealous of about me?",
    "What is the worst advice I ever gave you?",
    "What were you wrong about with me?",
    "When did you almost stop talking to me?",
    "What would you change about me if you could change one thing?",
    "Which of my friends could you never stand?",
    "What is my worst habit that I think nobody notices?",
    "What is the one thing you would never forgive me for?",
  ]],
  ["Funny", [
    "Which one of us would survive longer on the run, and why?",
    "What would I get arrested for?",
    "What would my reality show be called?",
    "What would you do first if we swapped lives for a day?",
    "What is the weirdest thing you know about me?",
    "What is my most unhinged opinion?",
    "What would I be famous for in a small town?",
    "What is the worst outfit you have ever seen me in?",
    "What animal am I, and do not be nice about it?",
    "What would you put on my gravestone?",
    "What job would I be fired from in one day?",
    "What is the most me thing I have ever done?",
  ]],
  ["Deep", [
    "What is one thing you have never told me?",
    "What do you want to ask me but have been scared to?",
    "What do you think I am lying to myself about?",
    "What do I not know I am good at?",
    "What are you scared of right now?",
    "When did you last cry, and what about?",
    "What do you wish somebody had told you at sixteen?",
    "What do people get wrong about you?",
    "What are you secretly proud of?",
    "What would you do if you knew nobody would judge you?",
    "Who do you still think about, and why?",
    "What do you need more of from me?",
  ]],
  ["What if", [
    "What do you think I will be doing in ten years?",
    "We win a million tonight. What is the first thing we do?",
    "You get to redo one day of your life. Which one?",
    "You can read my mind for one minute. When do you do it?",
    "We are stuck in an elevator for ten hours. How does it end?",
    "You get one honest answer from anybody alive. Who, and what do you ask?",
    "The world ends on Friday. What are we doing on Thursday?",
    "You have to move away tomorrow. What do you tell me tonight?",
    "If I called you at 3 a.m. for help, what would you guess I did?",
    "You can erase one thing from my memory. What is it?",
    "We start a business together. What is it, and how does it fail?",
    "If we met today for the first time, would we be friends?",
  ]],
]);
export const QUESTIONS = Object.freeze(GROUPS.flatMap(([, list]) => list));
